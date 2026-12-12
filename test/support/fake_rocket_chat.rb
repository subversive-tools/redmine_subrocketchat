# In-memory stand-in for the Rocket.Chat REST API (only the endpoints used by RocketChatHelper).
# Installed once by replacing RocketChatHelper.execute_request; it only takes effect while
# FakeRocketChat.current is set (see RocketChatTestCase), otherwise the real implementation is used.
class FakeRocketChat
  BOT_ID = 'BOTID'.freeze

  class << self
    attr_accessor :current

    def install!
      return if @installed

      helper = RedmineSubrocketchat::RocketChatHelper.singleton_class
      helper.send(:alias_method, :__real_execute_request, :execute_request)
      helper.send(:define_method, :execute_request) do |endpoint, http_method: Net::HTTP::Post, params: {}, success_action: nil|
        if FakeRocketChat.current
          FakeRocketChat.current.call(endpoint, params)
        else
          __real_execute_request(endpoint, http_method: http_method, params: params, success_action: success_action)
        end
      end
      helper.send(:private, :execute_request)
      @installed = true
    end
  end

  attr_reader :requests, :members, :users, :rooms

  def initialize
    @requests = []
    @rooms = {}
    @users = {}      # username(downcase) => id
    @members = [{ '_id' => BOT_ID, 'username' => 'rc_bot' }]
    @next_id = 0
  end

  # Registers a Rocket.Chat user (as if it already existed) and returns its id
  def add_user(username)
    @users[username.downcase] ||= "U#{@next_id += 1}"
  end

  # Puts a user into the (already existing) channel
  def add_member(username)
    id = add_user(username)
    @members << { '_id' => id, 'username' => username } unless @members.any? { |m| m['_id'] == id }
  end

  # Usernames in the channel, without the bot
  def usernames
    @members.reject { |m| m['_id'] == BOT_ID }.map { |m| m['username'] }.sort
  end

  def calls(prefix)
    @requests.select { |endpoint, _| endpoint.start_with?(prefix) }
  end

  def reset_requests!
    @requests.clear
  end

  def call(endpoint, params)
    @requests << [endpoint, params]
    path, query = endpoint.split('?', 2)
    q = Rack::Utils.parse_query(query.to_s)

    case path
    when 'groups.info'
      room = @rooms[q['roomName']]
      room ? { 'success' => true, 'group' => { '_id' => room } } : nil
    when 'groups.create'
      @rooms[params['name']] = 'ROOM1'
      { 'success' => true, 'group' => { '_id' => 'ROOM1' } }
    when 'groups.setTopic', 'groups.delete'
      { 'success' => true }
    when 'groups.members'
      count = [q['count'].to_i, 100].min
      count = 50 if count <= 0
      offset = q['offset'].to_i
      { 'success' => true, 'members' => @members[offset, count] || [], 'total' => @members.size, 'count' => count, 'offset' => offset }
    when 'users.info'
      id = @users[q['username'].to_s.downcase]
      id ? { 'success' => true, 'user' => { '_id' => id } } : nil
    when 'users.create'
      { 'success' => true, 'user' => { '_id' => add_user(params['username']) } }
    when 'groups.invite'
      username, = @users.find { |_, id| id == params['userId'] }
      return nil unless username

      @members << { '_id' => params['userId'], 'username' => username } unless @members.any? { |m| m['_id'] == params['userId'] }
      { 'success' => true }
    when 'groups.kick'
      @members.reject! { |m| m['_id'] == params['userId'] }
      { 'success' => true }
    else
      { 'success' => true }
    end
  end
end

FakeRocketChat.install!
