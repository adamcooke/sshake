# frozen_string_literal: true

require 'json'
require 'stringio'
require 'spec_helper'
require 'sshake/session'
require 'support/fake_ssh_connection'

describe SSHake::Session, '#execute exit status handling' do
  let(:log) { StringIO.new }
  let(:session) do
    described_class.new('host.example.com', 'user', klogger: Klogger.new(:ssh, destination: log, formatter: :json))
  end
  let(:fake) { SSHakeSpecSupport::FakeSSHConnection }

  def execute_with(steps, options = nil, command = 'some-command')
    @connection = SSHakeSpecSupport::FakeSSHConnection.new(steps)
    allow(Net::SSH).to receive(:start).and_return(@connection)
    session.execute(command, options)
  end

  def stderr_step(data)
    -> (ch) { ch.do_extended_data(1, data) }
  end

  def log_lines
    log.string.each_line.map { |line| JSON.parse(line) }
  end

  def exit_log_lines
    log_lines.select { |line| line['message'] == 'Exited' }
  end

  context 'when the server sends exit-status 0' do
    it 'is successful' do
      response = execute_with([fake.exit_status(0)])
      expect(response.success?).to be true
      expect(response.exit_code).to eq 0
      expect(response.exit_signal).to be_nil
    end

    it 'sends the exec request, EOF and close to the server' do
      execute_with([fake.exit_status(0)])
      constants = Net::SSH::Connection::Constants
      expect(@connection.sent_message_types).to eq [
        [constants::CHANNEL_REQUEST, 'exec'],
        [constants::CHANNEL_EOF, nil],
        [constants::CHANNEL_CLOSE, nil]
      ]
    end
  end

  context 'when the server sends exit-status 1' do
    it 'is not successful' do
      response = execute_with([fake.exit_status(1)])
      expect(response.success?).to be false
      expect(response.exit_code).to eq 1
    end

    it 'raises with the exit code when raising on errors' do
      expect { execute_with([fake.exit_status(1)], raise_on_error: true) }
        .to raise_error(SSHake::ExecutionError) do |e|
          expect(e.message).to include '(exit code: 1)'
          expect(e.message).not_to include 'exit signal'
        end
    end
  end

  context 'when the server sends exit-signal' do
    it 'is not successful and records the signal name' do
      response = execute_with([fake.exit_signal('KILL')])
      expect(response.success?).to be false
      expect(response.timeout?).to be false
      expect(response.exit_code).to be_nil
      expect(response.exit_signal).to eq 'KILL'
    end

    it 'logs the signal name' do
      execute_with([fake.exit_signal('KILL')])
      expect(exit_log_lines.size).to eq 1
      expect(exit_log_lines.first['exit_signal']).to eq 'KILL'
    end

    it 'raises with the signal name when raising on errors' do
      expect { execute_with([fake.exit_signal('KILL')], raise_on_error: true) }
        .to raise_error(SSHake::ExecutionError) do |e|
          expect(e.message).to include '(exit signal: KILL)'
          expect(e.message).not_to include 'exit code'
        end
    end

    it 'parses and logs the core dumped flag and error message' do
      response = execute_with([fake.exit_signal('SEGV', core_dumped: true, error_message: 'Segmentation fault')])
      expect(response.exit_signal).to eq 'SEGV'
      expect(exit_log_lines.first).to include(
        'exit_signal' => 'SEGV',
        'core_dumped' => true,
        'error_message' => 'Segmentation fault'
      )
    end

    it 'treats an empty payload as an unknown signal' do
      response = execute_with([fake.raw_exit_signal(Net::SSH::Buffer.new)])
      expect(response.success?).to be false
      expect(response.exit_signal).to eq 'UNKNOWN'
    end

    it 'scrubs a signal name that is not valid UTF-8' do
      response = execute_with([fake.exit_signal("K#{0xFF.chr}ILL")])
      expect(response.success?).to be false
      expect(response.exit_signal).to eq "K\uFFFDILL"
      expect(exit_log_lines.first['exit_signal']).to eq "K\uFFFDILL"
    end
  end

  context 'when the channel closes without an exit status' do
    it 'is not successful' do
      response = execute_with([])
      expect(response.success?).to be false
      expect(response.exit_code).to be_nil
      expect(response.exit_signal).to be_nil
    end

    it 'logs a warning' do
      execute_with([])
      warnings = log_lines.select { |line| line['severity'] == 'warn' }
      expect(warnings.size).to eq 1
      expect(warnings.first['message']).to match(/without an exit status/)
    end

    it 'raises when raising on errors' do
      expect { execute_with([], raise_on_error: true) }
        .to raise_error(SSHake::ExecutionError) do |e|
          expect(e.message).to include '(no exit status)'
        end
    end
  end

  context 'when stderr is not ASCII' do
    # Net::SSH delivers channel data as binary strings.
    let(:stderr) { "\xC3\xA9chec".b }

    # These examples check the error message, not the log. The [stderr] debug
    # line logs raw output, which the JSON formatter rejects under json 3.
    let(:session) do
      described_class.new('host.example.com', 'user', klogger: Klogger.new(:ssh, destination: log, formatter: :go))
    end

    it 'builds the error message with a scrubbed signal name' do
      steps = [stderr_step(stderr), fake.exit_signal("K#{0xFF.chr}ILL")]
      expect { execute_with(steps, raise_on_error: true) }
        .to raise_error(SSHake::ExecutionError) do |e|
          expect(e.message).to include "(stderr: \u00e9chec)"
          expect(e.message).to include "(exit signal: K\uFFFDILL)"
        end
    end

    it 'builds the error message with a non-ASCII command' do
      steps = [stderr_step(stderr), fake.exit_status(1)]
      expect { execute_with(steps, { raise_on_error: true }, "caf\u00e9") }
        .to raise_error(SSHake::ExecutionError) do |e|
          expect(e.message).to include "command: caf\u00e9 (stderr: \u00e9chec) (exit code: 1)"
        end
    end
  end

  context 'when the command times out without a signal' do
    it 'does not warn about a missing exit status' do
      response = execute_with([-> (_ch) { raise Timeout::Error }])
      expect(response.timeout?).to be true
      expect(log_lines.select { |line| line['severity'] == 'warn' }).to be_empty
    end
  end

  context 'when the command times out after a signal' do
    let(:steps) { [fake.exit_signal('KILL'), -> (_ch) { raise Timeout::Error }] }

    it 'records both the timeout and the signal' do
      response = execute_with(steps)
      expect(response.timeout?).to be true
      expect(response.exit_code).to eq(-255)
      expect(response.exit_signal).to eq 'KILL'
    end

    it 'includes both in the error message' do
      expect { execute_with(steps, raise_on_error: true) }
        .to raise_error(SSHake::ExecutionError) do |e|
          expect(e.message).to include '(exit code: -255) (exit signal: KILL)'
        end
    end
  end
end
