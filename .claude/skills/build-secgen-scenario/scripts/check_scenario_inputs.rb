#!/usr/bin/env ruby
# Check that every <input into="KEY"> in a scenario names a read_fact that the
# module it targets declares.
#
# Run from the SecGen root (or a worktree of it):
#   ruby .claude/skills/build-secgen-scenario/scripts/check_scenario_inputs.rb scenarios/tests/foo.xml [more.xml|dir ...]
# With no arguments it checks every scenario under scenarios/.
#
# For each module selector (vulnerability, service, utility, build, network,
# base, generator, encoder; nested ones included) it finds the modules the
# selector can pick, matching attributes the way SecGen does
# (Module#prepare_required_value: module_path, type and privilege anchored,
# other attributes such as read_fact unanchored), then checks each key the
# selector passes directly in <input into="..."> (iterations counts as a
# read_fact of every generator and encoder with a secgen_local/local.rb):
#   ERROR  no module the selector can pick declares the key as a read_fact
#   WARN   only some of them do: whether the input is used depends on the
#          random pick (add read_fact="KEY" to the selector, or narrow it)
# Exits 1 if there are errors. Uses only the Ruby standard library.

require 'rexml/document'

KINDS = {
  'vulnerability' => 'vulnerabilities', 'service' => 'services', 'utility' => 'utilities',
  'build' => 'build', 'network' => 'networks', 'base' => 'bases',
  'encoder' => 'encoders', 'generator' => 'generators'
}.freeze

unless File.directory?('modules') && File.directory?('scenarios')
  abort 'Run this from the SecGen root (the directory with modules/ and scenarios/).'
end

modules = Hash.new { |h, k| h[k] = [] }
KINDS.each do |kind, dir|
  Dir["modules/#{dir}/**/secgen_metadata.xml"].each do |file|
    root = REXML::Document.new(File.read(file)).root
    attrs = Hash.new { |h, k| h[k] = [] }
    root.elements.each { |e| attrs[e.name] << e.text.to_s.strip if e.elements.empty? }
    # Generators and encoders with a local.rb inherit --iterations from the
    # StringGenerator / StringEncoder base class (lib/objects/local_string_*.rb).
    if %w[generator encoder].include?(kind) && File.exist?(File.join(File.dirname(file), 'secgen_local', 'local.rb'))
      attrs['read_fact'] << 'iterations'
    end
    modules[kind] << { path: File.dirname(file), attrs: attrs }
  end
end

def candidates(selector, mods)
  mods.select do |m|
    selector.attributes.all? do |name, value|
      if name == 'module_path'
        value = "modules/#{value}" unless value.start_with?('modules/')
        Regexp.new("^#{value}$").match?(m[:path])
      elsif %w[type privilege].include?(name)
        m[:attrs][name].any? { |v| Regexp.new("^#{value}$").match?(v) }
      else
        m[:attrs][name].any? { |v| Regexp.new(value).match?(v) }
      end
    end
  end
end

files = ARGV.empty? ? ['scenarios'] : ARGV
files = files.flat_map { |f| File.directory?(f) ? Dir["#{f}/**/*.xml"].sort : [f] }

errors = 0
warnings = 0
files.each do |file|
  text = File.read(file)
  doc = REXML::Document.new(text)
  REXML::XPath.each(doc, '//*[local-name()="system"]') do |system|
    system_name = system.elements['*[local-name()="system_name"]']&.text
    REXML::XPath.each(system, './/*').each do |sel|
      next unless KINDS.key?(sel.name)
      keys = sel.elements.select { |e| e.name == 'input' && e.attributes['into'] }
                .map { |e| e.attributes['into'] }.uniq
      next if keys.empty?
      cands = candidates(sel, modules[sel.name])
      next if cands.empty? # unresolvable selectors are build-project's job
      label = "#{sel.name} #{sel.attributes.map { |k, v| "#{k}=\"#{v}\"" }.join(' ')}".strip
      keys.each do |key|
        readers = cands.count { |m| m[:attrs]['read_fact'].include?(key) }
        next if readers == cands.size
        lines = text.lines.each_index.select { |i| text.lines[i].include?("into=\"#{key}\"") }.map { |i| i + 1 }
        where = "#{file}:#{lines.join(',')} (system #{system_name}, <#{label}>)"
        if readers.zero?
          errors += 1
          names = cands.first(3).map { |m| m[:path].sub('modules/', '') }.join(', ')
          names += " +#{cands.size - 3}" if cands.size > 3
          puts "ERROR #{where}: input \"#{key}\" is not a read_fact of #{names}"
        else
          warnings += 1
          puts "WARN  #{where}: input \"#{key}\" is read by only #{readers} of #{cands.size} modules this selector can pick"
        end
      end
    end
  end
end

puts "#{files.size} scenario(s): #{errors} error(s), #{warnings} warning(s)"
exit(errors.zero? ? 0 : 1)
