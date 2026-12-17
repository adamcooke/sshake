# frozen_string_literal: true

require 'spec_helper'
require 'sshake/session'

describe SSHake::Session do
  subject(:session) { SSHake::Session.new(HOST, USER, klogger: Klogger.new(:ssh, destination: '/dev/null')) }

  context '#connect' do
    it 'should connect', :ssh_server do
      expect(session.connect).to be true
      expect(session.session).to be_a(Net::SSH::Connection::Session)
    end

    it 'provides session options to Net::SSH' do
      session = described_class.new('vm.example.com', 'bernard',
                                    port: 722,
                                    use_agent: true,
                                    klogger: Klogger.new(:ssh, destination: '/dev/null'))
      expect(Net::SSH).to receive(:start).with('vm.example.com', 'bernard', port: 722, use_agent: true)
      session.connect
    end
  end

  context '#connected?' do
    it 'should be false when not connected' do
      expect(session.connected?).to be false
    end

    it 'should be true when connected', :ssh_server do
      session.connect
      expect(session.connected?).to be true
    end
  end

  context '#disconnect' do
    it 'should disconnect', :ssh_server do
      session.connect
      expect(session.disconnect).to be true
    end
  end

  context '#execute' do
    it 'should work with a simple command', :ssh_server do
      response = session.execute('whoami')
      expect(response).to be_a(SSHake::Response)
      expect(response.exit_code).to eq 0
      expect(response.stdout).to eq "#{USER}\n"
    end

    it 'should receive options in block form', :ssh_server do
      stdout_block = []
      session.execute('whoami') do |r|
        r.stdout { |data| stdout_block << data }
      end
      expect(stdout_block).to include("#{USER}\n")
    end

    it 'should receive options in hash form', :ssh_server do
      stdout_block = []
      session.execute('whoami', stdout: proc { |data| stdout_block << data })
      expect(stdout_block).to include("#{USER}\n")
    end

    it 'should receive options as a ExecutionOptions instance', :ssh_server do
      stdout_block = []
      opts = SSHake::ExecutionOptions.new do |o|
        o.stdout { |data| stdout_block << data }
      end
      session.execute('whoami', opts)
      expect(stdout_block).to include("#{USER}\n")
    end

    it 'should timeout when timing out', :ssh_server do
      response = session.execute('sleep 7', timeout: 2)
      expect(response.time).to be < 3
      expect(response.timeout?).to be true
      expect(response.exit_code).to eq(-255)
    end

    it 'should not hang closing connections when timed out', :ssh_server do
      start_time = Time.now
      response = session.execute('sleep 7', timeout: 2)
      session.disconnect
      total_time = (Time.now - start_time).to_i
      expect(total_time).to be < 3
      expect(response.timeout?).to be true
      expect(response.exit_code).to eq(-255)
    end

    it 'should automatically establish a new connection after being killed', :ssh_server do
      session.execute('whoami')
      session.kill!
      response = session.execute('whoami')
      expect(response.success?).to be true
    end

    it 'should raise an error if that is what is required', :ssh_server do
      expect do
        session.execute('exit 1', raise_on_error: true)
      end.to raise_error(SSHake::ExecutionError) do |e|
        expect(e.message).to include '(exit code: 1)'
        expect(e.message).to include 'exit 1'
        expect(e.message).to include '(stderr: )'
      end
    end

    it 'should raise an error if the session is set to raise errors', :ssh_server do
      session.raise_on_error = true
      expect do
        session.execute('exit 1')
      end.to raise_error(SSHake::ExecutionError)
    end

    it 'should not raise an error if the session is set to raise errors but the command is not', :ssh_server do
      session.raise_on_error = true
      expect do
        session.execute('exit 1', raise_on_error: false)
      end.to_not raise_error
    end

    it 'should not raise an error if the session is set to raise errors but the command is not with block',
       :ssh_server do
      session.raise_on_error = true
      expect do
        session.execute('exit 1') do |r|
          r.raise_on_error false
        end
      end.to_not raise_error
    end

    it 'should not be successful if not successful', :ssh_server do
      expect do
        result = session.execute('exit 1')
        expect(result.success?).to be false
      end.to_not raise_error
    end

    it 'should allow files to be streamed to the remote', :ssh_server do
      session.execute('rm -rf /tmp/stream-test.txt')
      result = session.execute('cat > /tmp/stream-test.txt', file_to_stream: File.new(__FILE__))
      expect(result.bytes_streamed).to eq File.size(__FILE__)
      expect(session.execute('cat /tmp/stream-test.txt').stdout).to eq File.read(__FILE__)
    end
  end

  context '#write_data' do
    it 'should upload files', :ssh_server do
      data = "Hello world! #{SecureRandom.uuid}"
      result = session.write_data('/tmp/sshaketestfile', data)
      expect(result).to be true
      read = session.execute('cat /tmp/sshaketestfile')
      expect(read.stdout).to eq data
    end
  end

  context 'logging' do
    it 'should log output', :ssh_server do
      string_io = StringIO.new
      session.klogger = Klogger.new(:ssh, destination: string_io)
      session.execute('whoami')
      string_io.rewind
      output = string_io.read
      expect(output).to include('"message":"Connecting"')
      expect(output).to include('"message":"Executing command","command":"whoami"')
      expect(output).to include('"message":"Exited","exit_code":0')
    end
  end
end

describe SSHake::Session, '#write_data without a server' do
  subject(:session) do
    described_class.new('host.example.com', 'user', klogger: Klogger.new(:ssh, destination: log))
  end

  let(:log) { StringIO.new }
  let(:ssh) { instance_double(Net::SSH::Connection::Session, sftp: sftp) }
  let(:sftp) { instance_double(Net::SFTP::Session, file: file_factory) }
  let(:file_factory) { instance_double(Net::SFTP::Operations::FileFactory) }
  let(:file) { instance_double(Net::SFTP::Operations::File) }
  let(:written) { [] }
  let(:executed) { [] }
  # Every SFTP call, in order, as [method, path, *args]
  let(:sftp_calls) { [] }
  let(:staging_dir) { sftp_calls.assoc(:mkdir!)&.at(1) }
  let(:staged_file) { sftp_calls.assoc(:open)&.at(1) }
  let(:file_flags) { File::WRONLY | File::CREAT | File::EXCL }
  let(:sftp_error) { Net::SFTP::StatusException.new(Net::SFTP::Response.new(nil, code: 4)) }
  let(:execution_error) { SSHake::ExecutionError.new(response(1)) }
  let(:interrupt) { Interrupt.new }

  def response(exit_code)
    SSHake::Response.new.tap { |r| r.exit_code = exit_code }
  end

  def record_sftp_calls(sftp_double, *methods)
    methods.each do |method|
      allow(sftp_double).to receive(method) { |*args| sftp_calls << [method, *args] }
    end
  end

  before do
    session.instance_variable_set(:@session, ssh)
    record_sftp_calls(sftp, :mkdir!, :setstat!, :remove!, :rmdir!)
    allow(file_factory).to receive(:open) do |*args, &block|
      sftp_calls << [:open, *args]
      block.call(file)
    end
    allow(file).to receive(:write) { |chunk| written << chunk }
    allow(session).to receive(:execute) do |command, _options|
      executed << command
      response(0)
    end
  end

  context 'when the write succeeds' do
    it 'stages the data in a new owner-only directory and file, moves it and removes the directory' do
      expect(session.write_data('/etc/example', 'a' * 1500)).to be true

      expect(staging_dir).to match(/\A\/tmp\/sshake-tmp-\h{64}\z/)
      # A random name, so a directory at the destination never has a file of
      # the same name replaced by the mv
      expect(staged_file).to match(/\A#{Regexp.escape(staging_dir)}\/sshake-tmp-file-\h{64}\z/)
      expect(sftp_calls).to eq [
        [:mkdir!, staging_dir, { permissions: 0o700 }],
        # The server's umask applies to the mkdir and the open, so both modes
        # are set exactly: the directory before the open needs to enter it,
        # the file before the mv needs to read it
        [:setstat!, staging_dir, { permissions: 0o700 }],
        [:open, staged_file, file_flags, 0o600],
        [:setstat!, staged_file, { permissions: 0o600 }],
        [:rmdir!, staging_dir]
      ]
      expect(written).to eq ['a' * 1024, 'a' * 476]
      expect(executed).to eq ["mv #{staged_file} /etc/example"]
    end

    it 'moves the staged file only after it is uploaded' do
      expect(file).to receive(:write).ordered
      expect(session).to receive(:execute).with(/\Amv /, anything).ordered.and_return(response(0))
      expect(sftp).to receive(:rmdir!).ordered

      session.write_data('/etc/example', 'data')
    end

    it 'still returns true and logs when removing the staging directory fails' do
      allow(sftp).to receive(:rmdir!).and_raise(RuntimeError, 'rmdir failed')

      expect(session.write_data('/etc/example', 'data')).to be true
      expect(log.string).to include 'rmdir failed'
    end

    it 'evaluates an options block exactly once' do
      evaluations = 0
      session.write_data('/etc/example', 'data') do |o|
        evaluations += 1
        o.sudo
      end

      expect(evaluations).to eq 1
    end
  end

  context 'with a file_mode' do
    it 'sets the mode on the staged file after the upload and before the mv' do
      expect(file).to receive(:write).ordered
      expect(sftp).to receive(:setstat!).with(/sshake-tmp-file-/, anything).ordered do |*args|
        sftp_calls << [:setstat!, *args]
      end
      expect(session).to receive(:execute).with(/\Amv /, anything).ordered.and_return(response(0))

      expect(session.write_data('/etc/example', 'data', file_mode: 0o644)).to be true
      expect(sftp_calls).to include [:setstat!, staged_file, { permissions: 0o644 }]
    end

    it 'only runs the mv, so the destination is never chmodded' do
      expect(session.write_data('/etc/example', 'data', sudo: true, file_mode: 0o750)).to be true

      expect(executed).to match [a_string_matching(/\Amv \S+ \/etc\/example\z/)]
      expect(executed).to eq ["mv #{staged_file} /etc/example"]
      expect(sftp_calls.select { |call| call.first == :setstat! }).to eq [
        [:setstat!, staging_dir, { permissions: 0o700 }],
        [:setstat!, staged_file, { permissions: 0o750 }]
      ]
    end

    it 'moves with the given options (hash form)' do
      options = nil
      expect(session).to receive(:execute).once do |_, opts|
        options = opts
        response(0)
      end

      session.write_data('/etc/example', 'data', sudo: true, file_mode: 0o644)
      expect(options.sudo_user).to eq 'root'
      expect(options.file_mode).to eq 0o644
    end

    it 'accepts file_mode in block form' do
      options = nil
      expect(session).to receive(:execute).once do |_, opts|
        options = opts
        response(0)
      end

      result = session.write_data('/etc/example', 'data') do |o|
        o.sudo
        o.file_mode 0o640
      end
      expect(result).to be true
      expect(options.sudo_user).to eq 'root'
      expect(sftp_calls).to include [:setstat!, staged_file, { permissions: 0o640 }]
    end

    it 'accepts file_mode on a prebuilt ExecutionOptions' do
      options = SSHake::ExecutionOptions.new
      options.file_mode = 0o755
      expect(session).to receive(:execute).once.with(/\Amv /, options).and_return(response(0))

      expect(session.write_data('/etc/example', 'data', options)).to be true
      expect(sftp_calls).to include [:setstat!, staged_file, { permissions: 0o755 }]
    end

    [0o400, 0o7777].each do |mode|
      it format('accepts a mode of %04o', mode) do
        expect(session.write_data('/etc/example', 'data', file_mode: mode)).to be true
        expect(sftp_calls).to include [:setstat!, staged_file, { permissions: mode }]
      end
    end

    [
      ['the string "644"', '644'], ['false', false], ['-1', -1], ['0o10000', 0o10000],
      # Without owner read, a non-root mv across filesystems can't copy the
      # staged file and loses an existing destination
      ['0o000, without owner read', 0], ['0o200, without owner read', 0o200], ['0o377, without owner read', 0o377]
    ].each do |label, mode|
      it "rejects #{label} before connecting or uploading" do
        session.instance_variable_set(:@session, nil)
        expect(session).not_to receive(:connect)
        expect(sftp).not_to receive(:mkdir!)
        expect(file_factory).not_to receive(:open)
        expect(session).not_to receive(:execute)

        expect { session.write_data('/etc/example', 'data', file_mode: mode) }.to raise_error(ArgumentError)
      end
    end
  end

  context 'when the write fails after the staged file is opened' do
    [
      { name: 'the mv exits non-zero', setup: proc { allow(session).to receive(:execute).and_return(response(1)) } },
      { name: 'the mv raises', error: :execution_error,
        setup: proc { allow(session).to receive(:execute).and_raise(execution_error) } },
      { name: 'the mv is interrupted', error: :interrupt,
        setup: proc { allow(session).to receive(:execute).and_raise(interrupt) } },
      { name: 'the upload fails', error: :sftp_error,
        setup: proc { allow(file).to receive(:write).and_raise(sftp_error) } },
      { name: 'the upload is interrupted', error: :interrupt,
        setup: proc { allow(file).to receive(:write).and_raise(interrupt) } },
      { name: 'setting the file mode fails', error: :sftp_error, options: { file_mode: 0o644 },
        setup: proc { allow(sftp).to receive(:setstat!).with(/sshake-tmp-file-/, anything).and_raise(sftp_error) } }
    ].each do |scenario|
      context "because #{scenario[:name]}" do
        before { instance_exec(&scenario[:setup]) }

        define_method(:expect_original_failure) do
          write = -> { session.write_data('/etc/example', 'data', scenario.fetch(:options, {})) }
          if scenario[:error]
            expect(&write).to raise_error(send(scenario[:error]))
          else
            expect(write.call).to be false
          end
        end

        it 'removes the staged file, then the staging directory, and reports the original failure' do
          expect_original_failure

          expect(sftp_calls.last(2)).to eq [[:remove!, staged_file], [:rmdir!, staging_dir]]
        end

        it 'still reports the original failure and logs when the cleanup fails' do
          allow(sftp).to receive(:remove!).and_raise(RuntimeError, 'remove failed')
          expect(sftp).to receive(:rmdir!).and_raise(RuntimeError, 'rmdir failed')

          expect_original_failure

          expect(log.string).to include('remove failed').and include('rmdir failed')
        end
      end
    end

    it 'reconnects before cleaning up when the mv timed out' do
      new_ssh = instance_double(Net::SSH::Connection::Session)
      new_sftp = instance_double(Net::SFTP::Session)
      allow(new_ssh).to receive(:sftp).and_return(new_sftp)
      record_sftp_calls(new_sftp, :remove!, :rmdir!)
      allow(session).to receive(:execute) do
        session.instance_variable_set(:@session, nil) # as #kill! does on timeout
        response(0).tap(&:timeout!)
      end
      expect(session).to receive(:connect).once do
        session.instance_variable_set(:@session, new_ssh)
      end
      expect(sftp).not_to receive(:remove!)
      expect(sftp).not_to receive(:rmdir!)

      expect(session.write_data('/etc/example', 'data')).to be false
      expect(sftp_calls.last(2)).to eq [[:remove!, staged_file], [:rmdir!, staging_dir]]
    end
  end

  context 'when the staging fails' do
    # The server may have created the file before the open failed or was
    # interrupted, and the private directory holds nothing else, so the file
    # is removed too
    [
      ['fails', Net::SFTP::StatusException.new(Net::SFTP::Response.new(nil, code: 11))],
      ['is interrupted', Interrupt.new]
    ].each do |label, error|
      it "removes the staged file and the staging directory when the open #{label}" do
        staged_path = nil
        allow(file_factory).to receive(:open) do |path, *|
          staged_path = path
          raise error
        end
        expect(session).not_to receive(:execute)

        expect { session.write_data('/etc/example', 'data') }.to raise_error(error)
        expect(sftp_calls).to eq [
          [:mkdir!, staging_dir, { permissions: 0o700 }],
          [:setstat!, staging_dir, { permissions: 0o700 }],
          [:remove!, staged_path],
          [:rmdir!, staging_dir]
        ]
      end
    end

    it 'removes only the staging directory when setting its mode fails' do
      error = Net::SFTP::StatusException.new(Net::SFTP::Response.new(nil, code: 3))
      allow(sftp).to receive(:setstat!).and_raise(error)
      expect(file_factory).not_to receive(:open)
      expect(session).not_to receive(:execute)
      expect(sftp).not_to receive(:remove!)

      expect { session.write_data('/etc/example', 'data') }.to raise_error(error)
      expect(sftp_calls).to eq [[:mkdir!, staging_dir, { permissions: 0o700 }], [:rmdir!, staging_dir]]
    end

    it 'removes nothing when creating the staging directory fails' do
      error = Net::SFTP::StatusException.new(Net::SFTP::Response.new(nil, code: 4))
      allow(sftp).to receive(:mkdir!).and_raise(error)
      expect(file_factory).not_to receive(:open)
      expect(session).not_to receive(:execute)
      expect(sftp).not_to receive(:remove!)
      expect(sftp).not_to receive(:rmdir!)

      expect { session.write_data('/etc/example', 'data') }.to raise_error(error)
    end
  end
end
