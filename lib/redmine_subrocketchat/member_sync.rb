# lib/redmine_subrocketchat/member_sync.rb
#
# Keeps the members of the Rocket.Chat channel `rm_<identifier>` in sync with the Redmine project members.
#
# Redmine changes memberships in many ways that never touch the Member record itself
# (roles added/removed on an existing member, group membership changes, inherited roles from parent projects,
# role permission changes, locked users, ...). Instead of reacting to each event individually, every relevant
# event only *schedules* a debounced, full reconciliation of the affected project(s) after the DB commit.

require 'set'

module RedmineSubrocketchat
  module MemberSync
    DEBOUNCE_SECONDS = 1.5

    @mutex = Mutex.new
    @pending = Set.new
    @worker = nil

    class << self
      # Schedules a reconciliation of the Rocket.Chat channel members for the given project id(s)
      def schedule(*project_ids)
        ids = project_ids.flatten.compact.uniq
        return if ids.empty?
        return unless RedmineSubrocketchat::RocketChatHelper.configured?

        if Rails.env.test?
          ids.each { |id| sync_project(id) }
          return
        end

        @mutex.synchronize do
          @pending.merge(ids)
          start_worker unless @worker&.alive?
        end
      end

      # Immediately reconciles one project (used by the worker and tests)
      def sync_project(project_id)
        project = Project.find_by(id: project_id)
        return if project.nil? || project.archived?
        return unless project.module_enabled?(:rocket_chat)

        RedmineSubrocketchat::RocketChatHelper.sync_channel_and_members(project)
      rescue StandardError => e
        Rails.logger.error("Rocket.Chat member sync failed for project #{project_id}: #{e.class}: #{e.message}")
      end

      # Project ids with rocket_chat module where the user is a member
      def project_ids_for_user(user_id)
        Member.where(user_id: user_id).distinct.pluck(:project_id)
      end

      private

      def start_worker
        @worker = Thread.new do
          Thread.current.report_on_exception = false
          loop do
            sleep DEBOUNCE_SECONDS
            ids = @mutex.synchronize do
              batch = @pending.to_a
              @pending.clear
              batch
            end
            break if ids.empty? && @mutex.synchronize { @pending.empty? }

            run_in_rails_context do
              ids.each { |id| sync_project(id) }
            end
          end
        end
      end

      def run_in_rails_context(&block)
        wrapper = lambda do
          ActiveRecord::Base.connection_pool.with_connection(&block)
        end
        if Rails.application.respond_to?(:executor) && Rails.application.executor
          Rails.application.executor.wrap(&wrapper)
        else
          wrapper.call
        end
      end
    end
  end

  # Member: created / roles saved / destroyed
  module MemberPatch
    extend ActiveSupport::Concern

    included do
      after_commit :schedule_rocket_chat_member_sync
    end

    def schedule_rocket_chat_member_sync
      return if project_id.blank?

      RedmineSubrocketchat::MemberSync.schedule(project_id)
    end
  end

  # MemberRole: roles added/removed on existing members (direct, via groups, or inherited from parent projects)
  module MemberRolePatch
    extend ActiveSupport::Concern

    included do
      before_destroy :remember_rocket_chat_project_id
      after_commit :schedule_rocket_chat_member_sync, on: [:create, :update, :destroy]
    end

    def remember_rocket_chat_project_id
      @rocket_chat_project_id = member&.project_id
    end

    def schedule_rocket_chat_member_sync
      pid = @rocket_chat_project_id || Member.where(id: member_id).pluck(:project_id).first
      RedmineSubrocketchat::MemberSync.schedule(pid)
    end
  end

  # User: locked / unlocked / login changed -> affects every project the user is a member of
  module UserPatch
    extend ActiveSupport::Concern

    included do
      after_commit :schedule_rocket_chat_member_sync, on: :update
    end

    def schedule_rocket_chat_member_sync
      return unless saved_change_to_status? || saved_change_to_login?

      RedmineSubrocketchat::MemberSync.schedule(RedmineSubrocketchat::MemberSync.project_ids_for_user(id))
    end
  end

  # Role: :access_chat permission granted/revoked -> affects every project having members with this role
  module RolePatch
    extend ActiveSupport::Concern

    included do
      after_commit :schedule_rocket_chat_member_sync, on: :update
    end

    def schedule_rocket_chat_member_sync
      return unless saved_change_to_permissions?

      before, after = saved_change_to_permissions
      return if Array(before).map(&:to_sym).include?(:access_chat) == Array(after).map(&:to_sym).include?(:access_chat)

      ids = Member.joins(:member_roles).where(member_roles: { role_id: id }).distinct.pluck(:project_id)
      RedmineSubrocketchat::MemberSync.schedule(ids)
    end
  end

  # EnabledModule: Rocket.Chat module switched on for a project -> create channel and sync members
  module EnabledModulePatch
    extend ActiveSupport::Concern

    included do
      after_commit :schedule_rocket_chat_member_sync, on: :create
    end

    def schedule_rocket_chat_member_sync
      return unless name.to_s == 'rocket_chat'

      RedmineSubrocketchat::MemberSync.schedule(project_id)
    end
  end
end
