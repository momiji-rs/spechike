# frozen_string_literal: true

require "digest/sha2"
require "fileutils"
require "tempfile"

module SpecHike
  module Jar
    VERSION = "1.8.0"
    URL = "https://github.com/tlaplus/tlaplus/releases/download/v#{VERSION}/tla2tools.jar"
    SHA256 = "660e7b331afbf57249801377f8352d12d953c838bf94e1dedd6b4c42bc6766c8"
    PINNED_SHA256 = [
      SHA256,
      "146093074e502bcb04763af8c32bb70d29f7ce7bc1a0f1107b139725385dcf89",
      "b6cd3c359d6b9f5ee8af6699fb8e0e87606cbbff644954fbe79fd8f4b68da6f7"
    ].freeze

    module_function

    def path
      cache = ENV.fetch("XDG_CACHE_HOME") { File.join(Dir.home, ".cache") }
      File.expand_path(ENV.fetch("TLC_JAR") { File.join(cache, "spechike", "tla2tools-#{VERSION}.jar") })
    end

    def verified_sha256!(file, snapshot: nil)
      raise Error, "TLC JAR missing at #{file}. Run spechike install or set TLC_JAR." unless File.file?(file)
      FileUtils.cp(file, snapshot) if snapshot
      digest = Digest::SHA256.file(snapshot || file).hexdigest
      raise Error, "SHA-256 mismatch for TLC #{VERSION} at #{file}" unless PINNED_SHA256.include?(digest)

      digest
    end

    def verify!(file)
      verified_sha256!(file)
      File.expand_path(file)
    end

    def install(target = path, download: method(:download))
      require "open-uri"
      require "timeout"
      require "socket"
      require "openssl"
      return verify!(target) if File.exist?(target)

      FileUtils.mkdir_p(File.dirname(target))
      Tempfile.create(["tlc", ".jar"], File.dirname(target)) do |tmp|
        tmp.binmode
        download.call(tmp)
        tmp.close
        verify!(tmp.path)
        File.rename(tmp.path, target)
      end
      target
    rescue OpenURI::HTTPError, SystemCallError, Timeout::Error, SocketError, IOError, OpenSSL::SSL::SSLError => e
      raise Error, "TLC download failed (#{e.message}). Set TLC_JAR to a local copy."
    end

    def download(tmp)
      URI.open(URL, open_timeout: 10, read_timeout: 30) { |src| IO.copy_stream(src, tmp) }
    end
  end
end
