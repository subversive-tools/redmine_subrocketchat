require File.expand_path('../test_helper', __dir__)

# End-to-end tests of the Redmine member -> Rocket.Chat channel synchronization:
# real Redmine model callbacks, in-memory fake of the Rocket.Chat REST API.
class MemberSyncTest < ActiveSupport::TestCase
  Helper = RedmineSubrocketchat::RocketChatHelper

  def setup
    @fake = FakeRocketChat.new
    FakeRocketChat.current = @fake
    Setting.plugin_redmine_subrocketchat = {
      'rocket_chat_url' => 'http://rocketchat.test',
      'rocket_chat_url_internal' => '',
      'rocket_chat_user_id' => FakeRocketChat::BOT_ID,
      'rocket_chat_token' => 'token',
      'rocket_chat_token_secret' => '',
      'auto_create_users' => 'true',
      'auto_login_users' => 'true'
    }
    Setting.clear_cache if Setting.respond_to?(:clear_cache)

    @chat_role = Role.generate!(name: 'Chatter', permissions: [:view_issues, :access_chat])
    @plain_role = Role.generate!(name: 'Plain', permissions: [:view_issues])
    @project = Project.generate!(is_public: false)
    @project.enabled_module_names = @project.enabled_module_names + ['rocket_chat']
    @project.save!
    @user = User.generate!
    @fake.reset_requests!
  end

  def teardown
    FakeRocketChat.current = nil
  end

  # Sets the admin flag without callbacks: Redmine 4 would otherwise enqueue a security notification mail
  # that cannot be deserialized in the fixture-less test database.
  def generate_admin
    User.generate!.tap { |u| u.update_column(:admin, true) }.reload
  end

  def add_member(user, *roles, project: @project)
    Member.create!(project: project, principal: user, role_ids: roles.map(&:id))
  end

  test 'adding a member with chat access invites the user' do
    add_member(@user, @chat_role)
    assert_equal [@user.login], @fake.usernames
  end

  test 'adding a member without chat access does not invite the user' do
    add_member(@user, @plain_role)
    assert_equal [], @fake.usernames
  end

  test 'adding a chat role to an existing member (role-only change) invites the user' do
    member = add_member(@user, @plain_role)
    assert_equal [], @fake.usernames

    member.role_ids = [@plain_role.id, @chat_role.id]
    member.save!
    assert_equal [@user.login], @fake.usernames
  end

  test 'removing the chat role from a member kicks the user' do
    member = add_member(@user, @chat_role, @plain_role)
    assert_equal [@user.login], @fake.usernames

    member.role_ids = [@plain_role.id]
    member.save!
    assert_equal [], @fake.usernames
  end

  test 'removing a member kicks the user' do
    member = add_member(@user, @chat_role)
    member.destroy
    assert_equal [], @fake.usernames
  end

  test 'locking a user kicks the user' do
    add_member(@user, @chat_role)
    @user.update!(status: User::STATUS_LOCKED)
    assert_equal [], @fake.usernames
  end

  test 'unlocking a user invites the user again' do
    add_member(@user, @chat_role)
    @user.update!(status: User::STATUS_LOCKED)
    @user.update!(status: User::STATUS_ACTIVE)
    assert_equal [@user.login], @fake.usernames
  end

  test 'revoking :access_chat from a role kicks all its members, granting it invites them' do
    other = User.generate!
    add_member(@user, @chat_role)
    add_member(other, @chat_role)
    assert_equal [@user.login, other.login].sort, @fake.usernames

    @chat_role.remove_permission!(:access_chat)
    assert_equal [], @fake.usernames

    @chat_role.add_permission!(:access_chat)
    assert_equal [@user.login, other.login].sort, @fake.usernames
  end

  test 'users added to / removed from a member group are synchronized' do
    group = Group.generate!
    Member.create!(project: @project, principal: group, role_ids: [@chat_role.id])

    group.users << @user
    assert_equal [@user.login], @fake.usernames

    group.users.delete(@user)
    assert_equal [], @fake.usernames
  end

  test 'enabling the rocket_chat module synchronizes existing members' do
    project = Project.generate!(is_public: false)
    add_member(@user, @chat_role, project: project)
    assert_equal [], @fake.usernames

    project.enabled_module_names = project.enabled_module_names + ['rocket_chat']
    project.save!
    assert_equal [@user.login], @fake.usernames
  end

  test 'members of a closed project stay in the channel' do
    add_member(@user, @chat_role)
    @project.update_column(:status, Project::STATUS_CLOSED)
    Member.create!(project: @project.reload, principal: (late = User.generate!), role_ids: [@chat_role.id])

    assert_equal [@user.login, late.login].sort, @fake.usernames
  end

  test 'the bot is never kicked' do
    add_member(@user, @chat_role)

    Helper.sync_channel_and_members(@project)
    assert_includes @fake.members.map { |m| m['_id'] }, FakeRocketChat::BOT_ID
  end

  test 'administrators without a chat membership are kicked' do
    admin = generate_admin
    @fake.add_member(admin.login)
    add_member(@user, @chat_role)

    Helper.sync_channel_and_members(@project)
    assert_equal [@user.login], @fake.usernames
  end

  test 'administrators with a chat membership stay in the channel' do
    admin = generate_admin
    add_member(admin, @chat_role)

    Helper.sync_channel_and_members(@project)
    assert_equal [admin.login], @fake.usernames
  end

  test 'administrators who are members without a chat role are kicked' do
    admin = generate_admin
    @fake.add_member(admin.login)
    add_member(admin, @plain_role)

    Helper.sync_channel_and_members(@project)
    assert_equal [], @fake.usernames
  end

  test 'opening the chat (login token) does not invite administrators without a chat membership' do
    admin = generate_admin
    @fake.add_user(admin.login)

    Helper.create_user_login_token(admin, project: @project)
    assert_equal [], @fake.usernames
  end

  test 'opening the chat (login token) invites chat members that are missing in the channel' do
    member = add_member(@user, @chat_role)
    @fake.members.reject! { |m| m['username'] == @user.login }
    assert_equal [], @fake.usernames

    Helper.create_user_login_token(member.user, project: @project)
    assert_equal [@user.login], @fake.usernames
  end

  test 'chat UI access: chat members only, administrators only while unconfigured' do
    admin = generate_admin
    plain = User.generate!
    add_member(@user, @chat_role)
    add_member(plain, @plain_role)

    assert Helper.chat_ui_allowed?(@user, @project)
    assert_not Helper.chat_ui_allowed?(plain, @project)
    assert_not Helper.chat_ui_allowed?(admin, @project)
    assert_not Helper.chat_ui_allowed?(User.anonymous, @project)

    Setting.plugin_redmine_subrocketchat = Setting.plugin_redmine_subrocketchat.merge('rocket_chat_token' => '')
    Setting.clear_cache if Setting.respond_to?(:clear_cache)
    assert Helper.chat_ui_allowed?(admin, @project)
    assert_not Helper.chat_ui_allowed?(@user, @project)
  end

  test 'unknown Rocket.Chat members are removed, matching is case-insensitive' do
    @fake.add_member('some_stranger')
    @fake.add_member(@user.login.upcase)
    add_member(@user, @chat_role)

    Helper.sync_channel_and_members(@project)
    assert_equal [@user.login.upcase], @fake.usernames
  end

  test 'synchronization is idempotent' do
    add_member(@user, @chat_role)
    @fake.reset_requests!

    Helper.sync_channel_and_members(@project)
    assert_empty @fake.calls('groups.invite')
    assert_empty @fake.calls('groups.kick')
  end

  test 'channel members are fetched completely (pagination)' do
    250.times { |i| @fake.add_member("bulk_user_#{i}") }
    entries = Helper.send(:fetch_channel_member_entries, 'ROOM1')
    assert_equal 251, entries.size # 250 users + bot
  end

  test 'nothing happens while the plugin is not configured' do
    Setting.plugin_redmine_subrocketchat = Setting.plugin_redmine_subrocketchat.merge('rocket_chat_token' => '')
    Setting.clear_cache if Setting.respond_to?(:clear_cache)
    @fake.reset_requests!

    add_member(@user, @chat_role)
    assert_empty @fake.requests
  end

  test 'nothing happens for projects without the rocket_chat module' do
    project = Project.generate!(is_public: false)
    @fake.reset_requests!

    add_member(@user, @chat_role, project: project)
    assert_empty @fake.requests
  end
end
