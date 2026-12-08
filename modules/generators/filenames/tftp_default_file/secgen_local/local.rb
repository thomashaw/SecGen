#!/usr/bin/ruby
require_relative '../../../../../lib/objects/local_string_generator.rb'

# Picks one name from a TFTP default-file wordlist (by default the text config
# names that are in both Metasploit's and nmap's TFTP wordlists), skipping blank
# lines and names in a subdirectory.
class TftpDefaultFileGenerator < StringGenerator
  attr_accessor :wordlist

  def initialize
    super
    self.wordlist = []
    self.module_name = 'TFTP Default Filename Generator'
  end

  def get_options_array
    super + [['--wordlist', GetoptLong::OPTIONAL_ARGUMENT]]
  end

  def process_options(opt, arg)
    super
    case opt
    when '--wordlist'
      self.wordlist << arg
    end
  end

  def generate
    list = self.wordlist.empty? ? 'tftp_default_files' : self.wordlist.sample.chomp
    names = File.readlines("#{WORDLISTS_DIR}/#{list}").map(&:strip).reject { |n| n.empty? || n.include?('/') }
    self.outputs << names.sample
  end
end

TftpDefaultFileGenerator.new.run
