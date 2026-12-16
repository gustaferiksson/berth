require 'fileutils'
require 'io/console'
require 'json'
require 'securerandom'
require 'time'

root, role, claude_home, codex_home = ARGV
parent = role.start_with?('parent')
marker = ->(name) { File.join(root, name) }
mark = ->(name) { File.write(marker.call(name), '') }
wait_for = lambda do |name|
  until File.exist?(marker.call(name))
    exit if File.exist?(marker.call("exit-#{role}"))
    sleep 0.1
  end
end

STDIN.raw!
STDOUT.sync = true
print "\e[?2004h"
if role == 'unclaimed'
  mark.call('launch-unclaimed')
  wait_for.call('claim-unclaimed')
end

session = parent ? ENV.fetch('BERTH_SESSION_ID') : SecureRandom.uuid
cwd = Dir.pwd
log = File.join(root, "#{role}.received")
if parent
  sessions = File.join(claude_home, 'sessions')
  folder = File.join(claude_home, 'projects', cwd.gsub(/[^A-Za-z0-9]/, '-'))
  FileUtils.mkdir_p([sessions, folder])
  transcript = File.join(folder, "#{session}.jsonl")
  record = lambda do |type, text|
    entry = {
      type: type, uuid: SecureRandom.uuid, timestamp: Time.now.utc.iso8601(3), cwd: cwd, sessionId: session,
      message: { role: type, id: "msg_#{SecureRandom.uuid}", content: text }
    }
    File.open(transcript, 'a') { |file| file.puts(JSON.generate(entry)) }
  end
  status = lambda do |value|
    path = File.join(sessions, "#{$$}.json")
    state = { pid: $$, sessionId: session, cwd: cwd, kind: 'interactive', status: value, statusUpdatedAt: (Time.now.to_f * 1000).to_i }
    File.write("#{path}.tmp", JSON.generate(state))
    File.rename("#{path}.tmp", path)
  end
  record.call('user', 'Fixture parent is ready')
  record.call('assistant', 'Ready')
  status.call('idle')
else
  folder = File.join(codex_home, 'sessions', Time.now.utc.strftime('%Y/%m/%d'))
  FileUtils.mkdir_p(folder)
  transcript = File.join(folder, "rollout-#{Time.now.utc.strftime('%Y-%m-%dT%H-%M-%S')}-#{session}.jsonl")
  record = lambda do |type, payload|
    File.open(transcript, 'a') { |file| file.puts(JSON.generate(timestamp: Time.now.utc.iso8601(3), type: type, payload: payload)) }
  end
  record.call('session_meta', id: session, cwd: cwd, timestamp: Time.now.utc.iso8601(3), originator: 'codex-tui', thread_source: 'user')
  record.call('turn_context', cwd: cwd, model: 'gpt-test')
  print "\e]0;Ready\a"
end

mark.call("ready-#{role}")
input = ''.b
loop do
  break if File.exist?(marker.call("exit-#{role}"))
  next if IO.select([STDIN], nil, nil, 0.1).nil?

  byte = STDIN.getbyte
  break if byte.nil?
  if byte != 13 || input.end_with?("\e")
    input << byte
    next
  end

  text = input.force_encoding('UTF-8').scrub.gsub(/\e\[20[01]~/, '').gsub(/\e[\r\n]/, "\n")
  input = ''.b
  next if text.empty?

  File.open(log, 'a') { |file| file.puts(JSON.generate(text)) }
  if parent
    status.call('busy')
    record.call('user', text)
    wait_for.call('release-parent') if text == 'hold delivery'
    record.call('assistant', 'Acknowledged')
    status.call('idle')
  else
    print "\e]0;Working\a"
    record.call('event_msg', type: 'task_started')
    record.call('event_msg', type: 'user_message', message: text)
    mark.call("working-#{role}")
    wait_for.call("release-#{role}") if ['finished', 'running', 'missing', 'orphan', 'stop'].include?(role) && !text.include?('follow-up')
    wait_for.call("release-#{role}") if text == 'hold-stop'
    sleep 1
    record.call('event_msg', type: 'agent_message', phase: 'final', message: "#{role} reply to #{text.lines.last.to_s.strip}")
    record.call('event_msg', type: 'task_complete')
    print "\e]0;Ready\a"
    mark.call("finished-#{role}")
  end
end
