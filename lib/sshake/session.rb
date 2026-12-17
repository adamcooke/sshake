# frozen_string_literal: true

require 'net/ssh'
require 'net/sftp'
require 'timeout'
require 'sshake/error'
require 'sshake/response'
require 'sshake/base_session'

module SSHake
  class Session < BaseSession

    # Only create a new file, never write to an existing one
    TEMPORARY_FILE_FLAGS = File::WRONLY | File::CREAT | File::EXCL

    # The mode of the private directory #write_data stages its file in
    STAGING_DIRECTORY_MODE = 0o700

    # The underlying net/ssh session
    #
    # @return [Net::SSH::Session]
    attr_reader :session

    # Return the host to connect to
    #
    # @return [String]
    attr_reader :host

    # Create a new SSH session
    #
    # @return [Sshake::Session]
    def initialize(host, user = nil, **options)
      super
      @host = host
      @user = user
      @session_options = options
      @session_options.delete(:klogger)
    end

    # Return the username for the connection
    #
    # @return [String]
    def user
      @user || ENV.fetch('USER', nil)
    end

    # Return the port that will be connected to
    #
    # @return [Integer]
    def port
      @session_options[:port] || 22
    end

    # Connect to the SSH server
    #
    # @return [void]
    def connect
      klogger.debug 'Connecting', id: @id, host: @host, user: @user, port: @session_options[:port] || 22
      @session = Net::SSH.start(@host, user, **@session_options)
      true
    end

    # Is there an established SSH connection
    #
    # @return [Boolean]
    def connected?
      !@session.nil?
    end

    # Disconnect the underlying SSH connection
    #
    # @return [void]
    def disconnect
      return false if @session.nil?

      begin
        klogger.debug 'Closing connection', id: @id, host: @host
        @session.close
        klogger.debug 'Connection closed', id: @id, host: @host
      rescue StandardError => e
        logger.exception(e, 'Connection not closed')
        nil
      end
      @session = nil
      true
    end

    # Kill the underlying connection
    def kill!
      klogger.debug 'Attemping to shutdown', id: @id, host: @host
      @session.shutdown!
      klogger.debug 'Shutdown success', id: @id, host: @host
      @session = nil
    end

    # rubocop:disable Metrics/AbcSize
    def execute(commands, options = nil, &block)
      options = create_options(options, block)
      command_to_execute = prepare_commands(commands, options)
      
      # Execute the command
      response = Response.new
      response.command = command_to_execute
      connect unless connected?

      klogger.group(id: @id, host: @host) do
        klogger.info 'Executing command', command: command_to_execute, timeout: options.timeout

        begin
          channel = nil

          Timeout.timeout(options.timeout) do
            channel = @session.open_channel do |ch|
              response.start_time = Time.now

              channel.exec(command_to_execute) do |_, success|
                raise "Command \"#{command_to_execute}\" was unable to execute" unless success

                ch.send_data(options.stdin) if options.stdin

                if options.file_to_stream.nil? && options.sudo_password.nil?
                  klogger.debug 'Sending EOF to channel'
                  ch.eof!
                end

                ch.on_data do |_, data|
                  response.stdout += data
                  options.stdout&.call(data)
                  klogger.debug "[stdout] #{data.gsub(/\r/, '').strip}"
                end

                ch.on_extended_data do |_, _, data|
                  response.stderr += data.delete("\r")
                  options.stderr&.call(data)
                  klogger.debug "[stderr] #{data.gsub(/\r/, '').strip}"
                  if options.sudo_password && data =~ /^\[sshake-sudo-password\]:\s\z/
                    klogger.debug 'Sending sudo password', length: options.sudo_password.length
                    ch.send_data "#{options.sudo_password}\n"

                    if options.file_to_stream.nil?
                      klogger.debug 'Sending EOF after password'
                      ch.eof!
                    end
                  end
                end

                ch.on_request('exit-status') do |_, data|
                  response.exit_code = data.read_long&.to_i
                  klogger.info 'Exited', exit_code: response.exit_code
                end

                ch.on_request('exit-signal') do |_, data|
                  response.exit_signal = data.read_long
                end

                if options.file_to_stream
                  ch.on_process do |_, data|
                    next if ch.eof?

                    if ch.output.length < 128 * 1024
                      if data = options.file_to_stream.read(1024 * 1024)
                        ch.send_data(data)
                        response.bytes_streamed += data.bytesize
                      else
                        ch.eof!
                      end
                    end
                  end
                end
              end
            end
            channel.wait
          end
        rescue Timeout::Error
          klogger.debug 'Command timed out'
          kill!
          response.timeout!
        ensure
          response.finish_time = Time.now
        end
      end

      handle_response(response, options)
    end
    # rubocop:enable Metrics/AbcSize

    # Write data to a file on the remote host. The data is uploaded to an
    # owner-only (0o600) file in a new directory that only the SSH user can
    # enter, then moved into place with the given execution options (for
    # example, with sudo). The file's mode (0o600, or the file_mode option) is
    # set before it is moved, while it is still in that directory, and mv
    # keeps it. The staged file and directory are removed whether or not the
    # write succeeds.
    #
    # @return [Boolean] whether the file was written successfully
    def write_data(path, data, options = nil, &block)
      options = create_options(options, block)
      validate_file_mode(options.file_mode)
      connect unless connected?

      staging_dir = "/tmp/sshake-tmp-#{SecureRandom.hex(32)}"
      # A random name, so mv into an existing directory never replaces a file
      staged_file = "#{staging_dir}/sshake-tmp-file-#{SecureRandom.hex(32)}"
      created = nil
      moved = false
      begin
        @session.sftp.mkdir!(staging_dir, permissions: STAGING_DIRECTORY_MODE)
        created = :directory
        # The server's umask applies to the mkdir and the open, and can only
        # narrow their modes, so set each one exactly before relying on it
        @session.sftp.setstat!(staging_dir, permissions: STAGING_DIRECTORY_MODE)
        # The server may create the file even if the open then fails or is
        # interrupted, and nothing else can be in the private directory
        created = :file
        @session.sftp.file.open(staged_file, TEMPORARY_FILE_FLAGS, DEFAULT_FILE_MODE) { |f| upload(f, data) }
        @session.sftp.setstat!(staged_file, permissions: options.file_mode || DEFAULT_FILE_MODE)
        moved = execute("mv #{staged_file} #{path}", options).success?
      ensure
        # Runs for any exception, including Interrupt, so nothing is left in
        # /tmp
        remove_staged_path(staged_file) { |sftp| sftp.remove!(staged_file) } if created == :file && !moved
        remove_staged_path(staging_dir) { |sftp| sftp.rmdir!(staging_dir) } if created
      end
    end

    class << self

      def create(*args)
        session = new(*args)

        if recorder = Thread.current[:sshake_recorder]
          return RecordedSession.new(recorder, session)
        end

        session
      end

    end

    private

    def upload(file, data)
      d = data.dup.force_encoding('BINARY')
      file.write(d.slice!(0, 1024)) until d.empty?
    end

    # Best-effort removal which never raises, so the caller can report the
    # original failure. A timed out command kills the connection, so reconnect
    # first if needed.
    def remove_staged_path(path)
      connect unless connected?
      yield @session.sftp
    rescue StandardError => e
      begin
        klogger.exception(e, 'Failed to remove temporary file', id: @id, host: @host, path: path)
      rescue StandardError
        nil
      end
    end

  end
end
