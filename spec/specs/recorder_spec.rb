# frozen_string_literal: true

require 'spec_helper'
require 'sshake/recorder'
require 'sshake/response'
require 'sshake/execution_options'

describe SSHake::Recorder do
  subject(:recorder) { SSHake::Recorder.new(:example) }

  context '#load' do
    it 'returns nil' do
      expect(recorder.load).to be nil
    end
  end

  context '#record' do
    it 'adds the given command & options to the cache' do
      response = SSHake::Response.new
      response.stdout = "root\n"
      response.exit_code = 0
      response.start_time = Time.new(2020, 3, 1, 22)
      response.finish_time = Time.new(2020, 3, 1, 23)

      recorder.record('whoami', response)
      expect(recorder.cache['whoami']).to eq [
        connection: {},
        options: { timeout: 60 },
        response: {
          stdout: "root\n",
          stderr: '',
          exit_code: 0,
          start_time: 1_583_100_000,
          finish_time: 1_583_103_600
        }
      ]
    end
  end

  context '#play' do
    it 'returns the correct command when no options provided' do
      recorder.cache['whoami'] = [{
        connection: {},
        options: { timeout: 60 },
        response: {
          exit_code: 0,
          finish_time: 1_583_103_600,
          start_time: 1_583_100_000,
          stderr: '',
          stdout: "someuser\n"
        }
      }]

      response = recorder.play('whoami')
      expect(response).to be_a SSHake::Response
      expect(response.stdout).to eq "someuser\n"
      expect(response.exit_code).to eq 0
      expect(response.time).to eq 3600
    end

    it 'returns the correct command when no options provided' do
      recorder.cache['whoami'] = [
        {
          options: { timeout: 60, sudo_user: 'root' },
          response: {
            exit_code: 0,
            finish_time: 1_583_103_600,
            start_time: 1_583_100_000,
            stderr: '',
            stdout: "root\n"
          },
          connection: {}
        }
      ]

      response = recorder.play('whoami', options: SSHake::ExecutionOptions.from_hash(sudo: true))
      expect(response).to be_a SSHake::Response
      expect(response.stdout).to eq "root\n"
      expect(response.exit_code).to eq 0
      expect(response.time).to eq 3600
    end

    it 'returns the correct command scoped by connection' do
      recorder.cache['whoami'] = [
        {
          options: { timeout: 60 },
          response: {
            exit_code: 0,
            finish_time: 1_583_103_600,
            start_time: 1_583_100_000,
            stderr: '',
            stdout: "root\n"
          },
          connection: { hostname: 'host1', user: 'root', port: 22 }
        }
      ]

      response = recorder.play('whoami', connection: { hostname: 'host1', user: 'root', port: 22 })
      expect(response).to be_a SSHake::Response
      expect(response.stdout).to eq "root\n"
    end

    it 'returns nil when theres no match for the command' do
      expect(recorder.play('whoami')).to be nil
    end

    it 'returns nil when the options dont match' do
      recorder.cache['whoami'] = [{
        options: { timeout: 60 },
        response: {
          exit_code: 0,
          finish_time: 1_583_103_600,
          start_time: 1_583_100_000,
          stderr: '',
          stdout: "someuser\n"
        }
      }]

      expect(recorder.play('whoami', options: SSHake::ExecutionOptions.from_hash(sudo: true))).to be nil
    end

    it 'returns nil when the connection scope does not match' do
      recorder.cache['whoami'] = [
        {
          options: { timeout: 60 },
          response: {
            exit_code: 0,
            finish_time: 1_583_103_600,
            start_time: 1_583_100_000,
            stderr: '',
            stdout: "root\n"
          },
          connection: { hostname: 'host1', user: 'root', port: 22 }
        }
      ]

      response = recorder.play('whoami', connection: { hostname: 'host2', user: 'root', port: 22 })
      expect(response).to be nil
    end
  end

  context 'with redactions' do
    let(:options) do
      SSHake::ExecutionOptions.from_hash(redact: %w[s3cr3t-token sudo-pa55], sudo: { password: 'sudo-pa55' },
                                         stdin: 's3cr3t-token')
    end
    let(:response) do
      response = SSHake::Response.new
      response.stdout = "token=s3cr3t-token\n"
      response.stderr = 'used s3cr3t-token'
      response.start_time = Time.new(2020, 3, 1, 22)
      response.finish_time = Time.new(2020, 3, 1, 23)
      response
    end

    it 'records the command, output, options and connection redacted' do
      recorder.record('login s3cr3t-token', response, options: options, connection: { user: 'sudo-pa55' })
      expect(recorder.cache.keys).to eq ['login [FILTERED]']
      entry = recorder.cache['login [FILTERED]'].first
      expect(entry[:response][:stdout]).to eq "token=[FILTERED]\n"
      expect(entry[:response][:stderr]).to eq 'used [FILTERED]'
      expect(entry[:options][:sudo_password]).to eq '[FILTERED]'
      expect(entry[:options][:stdin]).to eq Digest::SHA1.hexdigest('[FILTERED]')
      expect(entry[:connection]).to eq(user: '[FILTERED]')
    end

    it 'plays a recording back for another secret value' do
      recorder.record('login s3cr3t-token', response, options: options, connection: { host: 'h' })
      other_options = SSHake::ExecutionOptions.from_hash(redact: %w[other-t0ken sudo-pa55],
                                                         sudo: { password: 'sudo-pa55' }, stdin: 'other-t0ken')
      played = recorder.play('login other-t0ken', options: other_options, connection: { host: 'h' })
      expect(played).to be_a SSHake::Response
      expect(played.stdout).to eq "token=[FILTERED]\n"
    end

    it 'records a redacted sudo user' do
      recorder.record('whoami', response, options: SSHake::ExecutionOptions.from_hash(redact: 's3cr3t-user',
                                                                                      sudo: 's3cr3t-user'))
      expect(recorder.cache['whoami'].first[:options][:sudo_user]).to eq '[FILTERED]'
    end

    it 'plays a recording back for another secret value in the connection' do
      recorder.record('whoami', response, options: SSHake::ExecutionOptions.from_hash(redact: 's3cr3t-user'),
                                          connection: { host: 'h', user: 's3cr3t-user' })
      played = recorder.play('whoami', options: SSHake::ExecutionOptions.from_hash(redact: 'other-user'),
                                       connection: { host: 'h', user: 'other-user' })
      expect(played).to be_a SSHake::Response
    end

    it 'does not redact the stdin digest, even when a secret occurs in it', :aggregate_failures do
      # stdin is the secret itself, so the recorded digest is that of
      # '[FILTERED]', and the secret is a substring of that digest.
      secret = Digest::SHA1.hexdigest('[FILTERED]')[10, 6]
      recorder.record('login', response, options: SSHake::ExecutionOptions.from_hash(redact: secret, stdin: secret))
      expect(recorder.cache['login'].first[:options][:stdin]).to eq Digest::SHA1.hexdigest('[FILTERED]')

      other_options = SSHake::ExecutionOptions.from_hash(redact: 'other-t0ken', stdin: 'other-t0ken')
      expect(recorder.play('login', options: other_options)).to be_a SSHake::Response
    end
  end

  context 'with a save_root set' do
    subject(:temp_root) { "/tmp/sshake-recorder-tmp-root-#{Time.now.to_i}-#{Process.pid}" }
    before { allow(SSHake::Recorder).to receive(:save_root).and_return(temp_root) }
    after { FileUtils.rm_rf(temp_root) }

    context '#load' do
      it 'loads from the file' do
        FileUtils.mkdir_p(temp_root)
        # rubocop:disable Layout/LineLength
        File.write(File.join(temp_root, 'example.yml'), "---\necho Hello again!:\n- :connection:\n    :host: \n    :user: adam\n    :port: 22\n  :options:\n    :timeout: 60\n  :response:\n    :stdout: 'Hello again!\n\n'\n    :stderr: ''\n    :exit_code: 0\n    :start_time: 1605865330\n    :finish_time: 1605865330\n")
        # rubocop:enable Layout/LineLength
        recorder.load
        expect(recorder.cache['echo Hello again!'][0]).to be_a Hash
      end
    end

    context '#record' do
      it 'saves to the save file when recording' do
        response = SSHake::Response.new
        response.stdout = "root\n"
        response.exit_code = 0
        response.start_time = Time.new(2020, 3, 1, 22)
        response.finish_time = Time.new(2020, 3, 1, 23)

        recorder.record('whoami', response)

        file_content = YAML.load_file(File.join(temp_root, 'example.yml'))
        expect(file_content).to be_a Hash
        expect(file_content['whoami']).to be_a Array
        expect(file_content['whoami'][0][:response][:stdout]).to eq "root\n"
      end
    end
  end
end
