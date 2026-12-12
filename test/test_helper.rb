# Locate Redmine's test_helper: relative to this plugin (plugins/<name>/test) or, when the plugin
# directory is a symlink/bind mount outside of the Redmine tree, relative to the working directory
# (rake redmine:plugins:test is run from the Redmine root).
redmine_test_helper = [
  File.expand_path('../../../test/test_helper', __dir__),
  File.expand_path('test/test_helper', Dir.pwd)
].find { |path| File.exist?("#{path}.rb") }
raise 'Redmine test_helper not found - run the tests from the Redmine root directory' unless redmine_test_helper

require redmine_test_helper

# Ensure Redmine's test fixtures are loadable (Rails 6.1 uses fixture_path=, Rails 7 uses fixture_paths=)
_redmine_fixtures = File.join(File.dirname(redmine_test_helper), 'fixtures')
if ActiveSupport::TestCase.respond_to?(:fixture_paths=)
  ActiveSupport::TestCase.fixture_paths = [_redmine_fixtures]
else
  ActiveSupport::TestCase.fixture_path = _redmine_fixtures
end

require File.expand_path('support/fake_rocket_chat', __dir__)
