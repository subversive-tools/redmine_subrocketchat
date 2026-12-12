# init.rb - Initialization file for the Redmine Subrocketchat plugin

require_relative 'lib/redmine_subrocketchat/settings_helper'
require_relative 'lib/redmine_subrocketchat/rocket_chat_helper'

Redmine::Plugin.register :redmine_subrocketchat do
  name 'Subrocketchat'
  author 'Stefan Mischke'
  description 'Seamless Rocket.Chat integration for Redmine via EmbeddedChat — featuring a persistent resizable sidebar, #issue live autocomplete, per-issue chat threads, and automatic channel/member synchronization.'
  version '2.0.2'
  url 'https://github.com/subversive-tools/redmine_subrocketchat'
  author_url 'https://github.com/modoq'
  requires_redmine version_or_higher: '4.0.0'

  # Register project module and authorizations for Rocket.Chat
  project_module :rocket_chat do
    permission :access_chat, {
      rocket_chat: [:show, :session_config, :issues, :issue_thread, :proxy]
    }
  end

  # Add Rocket.Chat tab in the project menu (chat members only; admins only while Rocket.Chat is not configured yet)
  menu :project_menu, :rocket_chat,
       { controller: 'rocket_chat', action: 'show' },
       caption: proc { I18n.t('rocketchat.init.menu_caption', default: 'Chat') },
       after: :wiki,
       param: :project_id,
       if: proc { |project| RedmineSubrocketchat::RocketChatHelper.chat_ui_allowed?(User.current, project) }

  # Plugin settings (visible in the Redmine admin panel)
  settings default: {
    'rocket_chat_url' => 'https://your-rocketchat-server.com',
    'rocket_chat_url_internal' => '',
    'rocket_chat_user_id' => '',
    'rocket_chat_token' => '',
    'rocket_chat_token_secret' => '',
    'show_sidebar' => 'true',
    'redmine_host_url' => '',
    'auto_login_users' => 'true',
    'auto_create_users' => 'true',
    'auto_create_issue_threads' => 'false',
    'post_issue_updates_to_thread' => 'true'
  }, partial: 'settings/rocket_chat_settings'
end

# Load hooks and model patches (controllers in app/controllers/ and routes in config/routes.rb are autoloaded by Redmine/Rails)
require_relative 'lib/redmine_subrocketchat/view_hooks'
require_relative 'lib/redmine_subrocketchat/project_patch'
require_relative 'lib/redmine_subrocketchat/member_patch'
require_relative 'lib/redmine_subrocketchat/issue_patch'

# Set up model patches, legacy settings migration, and default role permissions.
apply_subrocketchat_patches = lambda do
  Project.include(RedmineSubrocketchat::ProjectPatch) unless Project.included_modules.include?(RedmineSubrocketchat::ProjectPatch)
  Member.include(RedmineSubrocketchat::MemberPatch) unless Member.included_modules.include?(RedmineSubrocketchat::MemberPatch)
  MemberRole.include(RedmineSubrocketchat::MemberRolePatch) unless MemberRole.included_modules.include?(RedmineSubrocketchat::MemberRolePatch)
  User.include(RedmineSubrocketchat::UserPatch) unless User.included_modules.include?(RedmineSubrocketchat::UserPatch)
  Role.include(RedmineSubrocketchat::RolePatch) unless Role.included_modules.include?(RedmineSubrocketchat::RolePatch)
  EnabledModule.include(RedmineSubrocketchat::EnabledModulePatch) unless EnabledModule.included_modules.include?(RedmineSubrocketchat::EnabledModulePatch)
  Issue.include(RedmineSubrocketchat::IssuePatch) unless Issue.included_modules.include?(RedmineSubrocketchat::IssuePatch)

  begin
    if ActiveRecord::Base.connection.table_exists?('settings')
      RedmineSubrocketchat::SettingsHelper.migrate_legacy_settings!
    end
  rescue StandardError => e
    Rails.logger.warn("Subrocketchat init: Setup warning (#{e.message})")
  end
end

if defined?(Redmine::PluginLoader)
  # Redmine >= 5 (Redmine::PluginLoader): init.rb is itself executed inside Rails' `to_prepare` phase
  # (on boot and on every code reload). A nested `to_prepare` registered from here would never run
  # in production, so apply the patches right away.
  apply_subrocketchat_patches.call
else
  # Redmine 4: init.rb runs during initialization, models are only safe to touch in `to_prepare`.
  Rails.configuration.to_prepare(&apply_subrocketchat_patches)
end
