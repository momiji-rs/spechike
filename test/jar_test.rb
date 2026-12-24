# frozen_string_literal: true

require_relative "test_helper"

class JarTest < Minitest::Test
  Jar = SpecHike::Jar

  def test_cache_miss_and_hit
    Dir.mktmpdir do |dir|
      target = File.join(dir, "tools", "tlc.jar")
      source = Jar.verify!(Jar.path)
      installed = Jar.install(target, download: ->(tmp) { IO.copy_stream(source, tmp) })
      assert_equal target, installed
      assert_equal target, Jar.install(target, download: ->(_) { flunk "unexpected download" })
      assert_equal Digest::SHA256.file(source).hexdigest, Digest::SHA256.file(target).hexdigest
      File.open(target, "ab") { |io| io.write("altered") }
      assert_raises(SpecHike::Error) { Jar.install(target, download: ->(_) { flunk "unexpected download" }) }
      assert_raises(SpecHike::Error) { Jar.verify!(target) }
    end
  end

  def test_failed_download_leaves_no_partial_file
    Dir.mktmpdir do |dir|
      target = File.join(dir, "tlc.jar")
      assert_raises(SpecHike::Error) { Jar.install(target, download: ->(tmp) { tmp.write("truncated") }) }
      assert_empty Dir.children(dir)
      error = assert_raises(SpecHike::Error) { Jar.install(target, download: ->(_) { raise IOError }) }
      assert_match(/download failed/, error.message)
      assert_empty Dir.children(dir)
    end
  end

  def test_missing_jar
    assert_raises(SpecHike::Error) { Jar.verify!("missing.jar") }
  end

  def test_path_overrides
    cache, jar = ENV.values_at("XDG_CACHE_HOME", "TLC_JAR")
    ENV["TLC_JAR"] = "my-tools.jar"
    assert_equal File.expand_path("my-tools.jar"), Jar.path
    ENV.delete("TLC_JAR")
    ENV["XDG_CACHE_HOME"] = "/tmp/cache"
    assert_equal "/tmp/cache/spechike/tla2tools-#{Jar::VERSION}.jar", Jar.path
    ENV.delete("XDG_CACHE_HOME")
    assert Jar.path.start_with?(Dir.home)
  ensure
    ENV["XDG_CACHE_HOME"] = cache
    ENV["TLC_JAR"] = jar
  end
end
