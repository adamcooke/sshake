# frozen_string_literal: true

source 'https://rubygems.org'

git_source(:github) { |repo_name| "https://github.com/#{repo_name}" }

gemspec
group :development do
  gem 'rspec'
  gem 'rspec-core'
  gem 'rspec-expectations'
  gem 'rspec-mocks'
  # Pinned so new cops in a RuboCop release cannot fail CI on unrelated changes.
  gem 'rubocop', '~> 1.93.0'
end
