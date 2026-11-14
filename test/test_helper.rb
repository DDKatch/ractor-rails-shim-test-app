ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"

module ActiveSupport
  class TestCase
    # Run tests in parallel with specified workers. JRuby has no fork — the
    # default `with: :processes` executor raises NotImplementedError there —
    # so JRuby runs the threads executor (real OS threads, shared heap).
    if defined?(JRUBY_VERSION)
      parallelize(workers: :number_of_processors, with: :threads)
    else
      parallelize(workers: :number_of_processors)
    end

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    # Add more helper methods to be used by all tests here...
  end
end
