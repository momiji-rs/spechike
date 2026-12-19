# frozen_string_literal: true

require_relative "test_helper"
require "spechike/cli"
require "stringio"

class CLITest < Minitest::Test
  def setup
    @out = StringIO.new
    @err = StringIO.new
  end

  def cli(*args)
    SpecHike::CLI.run(args, output: @out, errors: @err)
  end

  def test_usage
    assert_equal 0, cli("--help")
    assert_includes @out.string, "Model.tla"
    assert_equal 2, cli
    assert_includes @err.string, "Usage"
  end

  def test_version
    assert_equal 0, cli("--version")
    assert_equal SpecHike::VERSION, @out.string.chomp
  end

  def test_installed_jar
    assert_equal 0, cli("install")
    assert_equal SpecHike::Jar.path, @out.string.chomp
  end

  def test_success
    assert_equal 0, cli("examples/Stock.tla", "examples/safe.cfg")
    assert_equal "passed", JSON.parse(@out.string).fetch("status")
    assert_empty @err.string
  end

  def test_counterexample
    assert_equal 1, cli("examples/Stock.tla", "examples/unsafe.cfg")
    assert_equal "Nonnegative", JSON.parse(@out.string).fetch("invariant")
    assert_empty @err.string
  end

  def test_input_failure
    assert_equal 2, cli("examples/Stock.tla", "missing.cfg")
    assert_includes @err.string, "Missing file"
    assert_empty @out.string
  end
end
