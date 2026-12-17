# frozen_string_literal: true

$LOAD_PATH.unshift(File.expand_path('../lib', __dir__))

TEST_ROOT = File.expand_path(__dir__)

HOST = ENV.fetch('HOST', nil)
USER = ENV.fetch('USER', nil)

RSpec.configure do |config|
  config.color = true

  config.expect_with :rspec do |expectations|
    expectations.include_chain_clauses_in_custom_matcher_descriptions = true
  end

  config.mock_with :rspec do |mocks|
    mocks.verify_partial_doubles = true
  end

  # Examples tagged :ssh_server connect to a real SSH server at HOST.
  config.before(:each, :ssh_server) do
    skip 'needs a real SSH server: set HOST to run' if HOST.to_s.empty?
  end
end
