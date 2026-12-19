# frozen_string_literal: true

require "digest/sha2"
require "fileutils"
require "tempfile"

module SpecHike
  module Jar
    VERSION = "1.8.0"
    URL = "https://github.com/tlaplus/tlaplus/releases/download/v#{VERSION}/tla2tools.jar"
    SHA256 = "b6cd3c359d6b9f5ee8af6699fb8e0e87606cbbff644954fbe79fd8f4b68da6f7"

    module_function

    def path
      cache = ENV.fetch("XDG_CACHE_HOME") { File.join(Dir.home, ".cache") }
      File.expand_path(ENV.fetch("TLC_JAR") { File.join(cache, "spechike", "tla2tools-#{VERSION}.jar") })
    end

    def verify!(file)
      raise Error, "TLC JAR missing at #{file}. Run spechike install or set TLC_JAR." unless File.file?(file)
      raise Error, "SHA-256 mismatch for TLC #{VERSION} at #{file}" unless Digest::SHA256.file(file).hexdigest == SHA256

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
