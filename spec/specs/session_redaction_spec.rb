# frozen_string_literal: true

require 'json'
require 'stringio'
require 'tmpdir'
require 'spec_helper'
require 'sshake/session'
require 'sshake/recorded_session'

module SessionRedactionSpec

  # Stands in for a Net::SSH channel and replays scripted output. As with the
  # real channel, the block given to open_channel only runs on #wait.
  class FakeChannel

    ExitStatus = Struct.new(:code) do
      def read_long
        code
      end
    end

    attr_accessor :open_block
    attr_reader :exec_commands, :sent_data, :output

    def initialize(success: true, stdout: [], stderr: [], exit_code: 0)
      @success = success
      @stdout = stdout
      @stderr = stderr
      @exit_code = exit_code
      @exec_commands = []
      @sent_data = []
      @requests = {}
      @output = String.new
      @eof = false
    end

    def exec(command, &block)
      @exec_commands << command.dup
      @exec_block = block
    end

    def send_data(data)
      @sent_data << data.dup
    end

    def eof!
      @eof = true
    end

    def eof?
      @eof
    end

    def on_data(&block)
      @on_data = block
    end

    def on_extended_data(&block)
      @on_extended_data = block
    end

    def on_request(type, &block)
      @requests[type] = block
    end

    def on_process(&block)
      @on_process = block
    end

    def wait
      @open_block.call(self)
      @exec_block.call(self, @success)
      @stdout.each { |data| @on_data.call(self, data) }
      @stderr.each { |data| @on_extended_data.call(self, 1, data) }
      @requests['exit-status']&.call(self, ExitStatus.new(@exit_code))
    end

  end

  # Stands in for Net::SSH::Connection::Session, handing out one scripted
  # channel per command.
  class FakeSession

    def initialize(channels)
      @channels = channels.dup
    end

    def open_channel(&block)
      channel = @channels.shift
      raise 'No more fake channels' if channel.nil?

      channel.open_block = block
      channel
    end

  end

end

describe SSHake::Session do
  let(:secret) { 's3cr3t-token' }
  let(:command) { "curl -H 'Authorization: Bearer #{secret}' https://example.com/api" }
  let(:log) { StringIO.new }
  let(:klogger) { Klogger.new(:ssh, destination: log, formatter: :json) }
  subject(:session) { SSHake::Session.new('fake.example.com', 'deploy', klogger: klogger) }

  def fake_ssh(*channels)
    allow(Net::SSH).to receive(:start).and_return(SessionRedactionSpec::FakeSession.new(channels))
    channels.first
  end

  def log_text
    log.string
  end

  def log_messages
    log.string.lines.map { |line| JSON.parse(line)['message'] }
  end

  context 'with redact' do
    it 'sends the real command, with its sudo prefix, while logging and returning it redacted' do
      channel = fake_ssh(SessionRedactionSpec::FakeChannel.new(stdout: ["ok\n"]))

      response = session.execute(command, redact: secret, sudo: true)

      expect(channel.exec_commands).to eq ["sudo -u root #{command}"]
      expect(log_text).to include '"command":"sudo -u root curl -H \'Authorization: Bearer [FILTERED]\''
      expect(log_text).not_to include secret
      expect(response.command).to eq "sudo -u root curl -H 'Authorization: Bearer [FILTERED]' https://example.com/api"
    end

    it 'leaves output out of the log, even a secret split across chunks, but returns it raw' do
      channel = SessionRedactionSpec::FakeChannel.new(
        stdout: ['token: s3cr3', "t-token\n"],
        stderr: ['warning: s3c', "r3t-token\n"]
      )
      fake_ssh(channel)
      stdout_chunks = []
      stderr_chunks = []

      response = session.execute('cat /etc/app/token') do |r|
        r.redact secret
        r.stdout { |data| stdout_chunks << data }
        r.stderr { |data| stderr_chunks << data }
      end

      expect(log_text).not_to include '[stdout]'
      expect(log_text).not_to include '[stderr]'
      expect(log_text).not_to include 's3cr3'
      expect(log_text).not_to include 't-token'
      expect(log_messages).to include 'Executing command', 'Exited'
      expect(response.stdout).to eq "token: s3cr3t-token\n"
      expect(response.stderr).to eq "warning: s3cr3t-token\n"
      expect(stdout_chunks).to eq ['token: s3cr3', "t-token\n"]
      expect(stderr_chunks).to eq ['warning: s3c', "r3t-token\n"]
    end

    it 'still answers the sudo password prompt' do
      channel = fake_ssh(SessionRedactionSpec::FakeChannel.new(stderr: ['[sshake-sudo-password]: ']))

      response = session.execute(command, redact: [secret, 'sudo-pa55'], sudo: { password: 'sudo-pa55' })

      expect(response.success?).to be true
      expect(channel.sent_data).to eq ["sudo-pa55\n"]
      expect(channel.eof?).to be true
      expect(log_messages).to include 'Sending sudo password'
      expect(log_text).not_to include '[stderr]'
      expect(log_text).not_to include secret
    end

    it 'redacts the command and stderr in the raised ExecutionError but not its response' do
      fake_ssh(SessionRedactionSpec::FakeChannel.new(stderr: ["401 for #{secret}\r\n"], exit_code: 1))

      expect do
        session.execute(command, redact: secret, raise_on_error: true)
      end.to raise_error(SSHake::ExecutionError) { |e|
        expect(e.message).to include "Bearer [FILTERED]'"
        expect(e.message).to include '(stderr: 401 for [FILTERED]'
        expect(e.message).not_to include secret
        expect(e.response.stderr).to eq "401 for #{secret}\n"
      }
    end

    it 'redacts the command only once in the ExecutionError message' do
      fake_ssh(SessionRedactionSpec::FakeChannel.new(stderr: ["denied\n"], exit_code: 1))

      expect do
        session.execute('login FILTER', redact: 'FILTER', raise_on_error: true)
      end.to raise_error(SSHake::ExecutionError,
                         "Failed to execute command: login [FILTERED] (stderr: denied\n) (exit code: 1)")
    end

    it 'redacts a secret that is not valid UTF-8 text' do
      key = "k\xFFey".dup.force_encoding(Encoding::UTF_8)
      fake_ssh(SessionRedactionSpec::FakeChannel.new(stderr: ["bad key\n"], exit_code: 1))

      expect do
        session.execute("install-key #{key}", redact: key, raise_on_error: true)
      end.to raise_error(SSHake::ExecutionError,
                         "Failed to execute command: install-key [FILTERED] (stderr: bad key\n) (exit code: 1)")
      expect(log_text).to include '"command":"install-key [FILTERED]"'
    end

    it 'sends stdin raw' do
      channel = fake_ssh(SessionRedactionSpec::FakeChannel.new)

      session.execute('login --token-stdin', redact: secret, stdin: "#{secret}\n")

      expect(channel.sent_data).to eq ["#{secret}\n"]
    end

    it 'redacts the command in the error raised when the server refuses to run it' do
      fake_ssh(SessionRedactionSpec::FakeChannel.new(success: false))

      expect do
        session.execute(command, redact: secret)
      end.to raise_error(RuntimeError) { |e|
        expect(e.message).to include 'Bearer [FILTERED]'
        expect(e.message).not_to include secret
      }
    end
  end

  context 'with a logger destination that modifies what it is given' do
    before do
      klogger.add_destination(proc do |_logger, payload, _group_ids|
        payload.each_value { |value| value.gsub!('curl', 'CURL') if value.is_a?(String) && !value.frozen? }
      end)
    end

    it 'sends the original command when there are no redactions' do
      channel = fake_ssh(SessionRedactionSpec::FakeChannel.new)
      session.execute(command)
      expect(log_text).to include 'CURL'
      expect(channel.exec_commands).to eq [command]
    end

    it 'sends the original command when there are redactions' do
      channel = fake_ssh(SessionRedactionSpec::FakeChannel.new)
      session.execute(command, redact: secret)
      expect(log_text).to include 'CURL'
      expect(channel.exec_commands).to eq [command]
    end
  end

  context 'with log_output false' do
    it 'leaves output out of the log but still logs the command' do
      fake_ssh(SessionRedactionSpec::FakeChannel.new(stdout: ["-----BEGIN KEY-----\n"], stderr: ["note\n"]))

      response = session.execute('cat key.pem', log_output: false)

      expect(log_text).to include '"message":"Executing command","command":"cat key.pem"'
      expect(log_text).not_to include '[stdout]'
      expect(log_text).not_to include '[stderr]'
      expect(log_text).not_to include 'BEGIN KEY'
      expect(response.stdout).to eq "-----BEGIN KEY-----\n"
      expect(response.command).to eq 'cat key.pem'
    end
  end

  context 'without redact or log_output' do
    it 'logs the command and its output as before' do
      channel = fake_ssh(SessionRedactionSpec::FakeChannel.new(stdout: ["hello\r\n"], stderr: ["oops\n"]))

      response = session.execute('echo hello')

      expect(channel.exec_commands).to eq ['echo hello']
      expect(log_text).to include '"message":"Executing command","command":"echo hello","timeout":60'
      expect(log_messages).to eq [
        'Connecting', 'Executing command', 'Sending EOF to channel', '[stdout] hello', '[stderr] oops', 'Exited'
      ]
      expect(response.command).to eq 'echo hello'
    end
  end

  context 'when recorded' do
    let(:recorder) { SSHake::Recorder.new('redaction') }
    subject(:recorded_session) { SSHake::RecordedSession.new(recorder, session) }

    around do |example|
      Dir.mktmpdir('sshake-redaction') do |dir|
        @save_root = dir
        example.run
      end
    end

    before { allow(SSHake::Recorder).to receive(:save_root).and_return(@save_root) }

    it 'saves no secrets and replays the recording for another secret value' do
      fake_ssh(SessionRedactionSpec::FakeChannel.new(
                 stdout: ["token=#{secret}\n"],
                 stderr: ['[sshake-sudo-password]: ']
               ))
      sudo = { user: 'app', password: 'sudo-pa55' }

      first = recorded_session.execute(command, redact: [secret, 'sudo-pa55'], sudo: sudo)

      expect(first.cached?).to be false
      expect(first.stdout).to eq "token=#{secret}\n"
      saved = File.read(File.join(@save_root, 'redaction.yml'))
      expect(saved).not_to include secret
      expect(saved).not_to include 'sudo-pa55'
      expect(saved).to include "Bearer [FILTERED]'"
      expect(saved).to include 'token=[FILTERED]'

      other_secret = 'other-t0ken'
      replayed = recorded_session.execute(command.sub(secret, other_secret),
                                          redact: [other_secret, 'sudo-pa55'], sudo: sudo)

      expect(replayed.cached?).to be true
      expect(replayed.stdout).to eq "token=[FILTERED]\n"

      reloaded = SSHake::Recorder.new('redaction')
      reloaded.load
      third_secret = 'third-t0ken'
      from_file = SSHake::RecordedSession.new(reloaded, session)
                                         .execute(command.sub(secret, third_secret),
                                                  redact: [third_secret, 'sudo-pa55'], sudo: sudo)

      expect(from_file.cached?).to be true
      expect(from_file.stdout).to eq "token=[FILTERED]\n"
    end
  end
end
