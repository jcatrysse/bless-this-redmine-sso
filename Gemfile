# frozen_string_literal: true

source 'https://rubygems.org'

gem 'jwt', '>= 3.2.0'

group :development, :test do
  gem 'rspec-rails' unless dependencies.any? { |d| d.name == 'rspec-rails' }
end
