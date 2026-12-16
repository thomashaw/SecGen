# Where SecGen keeps its --read-options file, and how to read one value out of it.
#
# Only the scripts/ helpers used to know this, so any option kept in that file reached a build only when the
# caller remembered to pass --read-options (scripts/secgen-dev-run does; a direct secgen.rb run does not).
# For a credential that every client of a build depends on, that is too easy to leave out, so secgen.rb
# resolves the file itself and falls back to the value kept there.
#
# The search order matches scripts/lib/common.sh:
#   1. $SECGEN_CONF
#   2. secgen.conf in the main checkout (a worktree has no copy of its own)
#   3. ~/.config/secgen/secgen.conf
#
# None of these is in the repo: the checkout's copy is gitignored, so a credential kept in one is never
# committed and needs no history rewriting afterwards.
class OptionsFile
  # @return [String, nil] path of the first options file that exists
  def self.path
    candidates.find { |candidate| File.file?(candidate) }
  end

  def self.candidates
    [ENV['SECGEN_CONF'],
     File.join(main_checkout, 'secgen.conf'),
     File.join(Dir.home, '.config', 'secgen', 'secgen.conf')].compact
  end

  # The main checkout holds the gitignored options file; a worktree's .git is a file pointing back at it.
  def self.main_checkout
    git = File.join(ROOT_DIR, '.git')
    return ROOT_DIR unless File.file?(git)

    gitdir = File.read(git)[/gitdir:\s*(.+)/, 1].to_s.strip
    return ROOT_DIR if gitdir.empty?

    # <main>/.git/worktrees/<name> -> <main>
    File.expand_path(File.join(gitdir, '..', '..', '..'))
  end

  # Value of one option, e.g. read('--llm-api-key'), from the first candidate file that carries it. The scripts
  # stop at the first file that exists; this looks through all of them, so a host whose main options file cannot
  # be edited (a deployed build server) can still be given one option in ~/.config/secgen/secgen.conf without the
  # key going anywhere near the repo. Files are whitespace-separated "--option value" pairs, the format
  # --read-options parses. Never log the result: these are credentials.
  def self.read(option, files = candidates)
    Array(files).each do |file|
      value = read_from(file, option)
      return value if value
    end
    nil
  end

  # @return [String, nil] path of the first candidate carrying this option, for messages about a missing one
  def self.path_with(option)
    candidates.find { |file| read_from(file, option) }
  end

  def self.read_from(file, option)
    return nil unless file && File.file?(file)

    fields = File.read(file).split
    index = fields.index(option)
    value = index && fields[index + 1]
    # an option given with no value swallows the next option otherwise
    return nil if value.nil? || value.start_with?('--')

    value
  end
end
