# frozen_string_literal: true

require 'sshake/execution_options_dsl'
require 'sshake/redaction'

module SSHake
  class ExecutionOptions

    def initialize
      @redactions = []
      dsl = ExecutionOptionsDSL.new(self)
      yield dsl if block_given?
    end

    # The timeout
    #
    # @return [Integer]
    def timeout
      @timeout || self.class.default_timeout
    end
    attr_writer :timeout

    # The user to execute sudo commands as. If nil, commands will
    # not be executed with sudo.
    #
    # @return [String]
    attr_accessor :sudo_user

    # The password to be provided to the interactive sudo prompt
    #
    # @return [String]
    attr_accessor :sudo_password

    # Should errors be raised?
    #
    # @return [Boolean]
    attr_accessor :raise_on_error

    # The data to pass to stdin when executing this command
    #
    # @return [String]
    attr_accessor :stdin

    # A proc to call whenever data is received on stdout
    #
    # @return [Proc]
    attr_accessor :stdout

    # A proc to call whenever data is received on stderr
    #
    # @return [Proc]
    attr_accessor :stderr

    # A file that you wish to stream to the remote channel
    # with the current commend
    #
    # @return [File]
    attr_accessor :file_to_stream

    # Values to replace with [FILTERED] wherever this command or its output is
    # logged, raised or recorded. The command sent to the server is unchanged.
    #
    # @return [Array<String>]
    attr_reader :redactions

    def redactions=(values)
      @redactions = Redaction.normalize(values)
    end

    # Set to false to leave this command's output out of the log
    #
    # @return [Boolean, nil]
    attr_writer :log_output

    # Should errors be raised
    #
    # @return [Boolean]
    def raise_on_error?
      !!@raise_on_error
    end

    # Should output be logged? Even when true, output is not logged for a
    # command with redactions, as a secret may be split across chunks.
    #
    # @return [Boolean]
    def log_output?
      @log_output != false
    end

    # Return a copy of the given value with every redaction replaced by
    # [FILTERED]. Values that aren't Strings are returned as they are.
    #
    # @param [Object] value
    # @return [Object]
    def redact(value)
      Redaction.redact(value, @redactions)
    end

    class << self

      # Return the default timeout
      #
      # @return [Integer]
      def default_timeout
        @default_timeout || 60
      end
      attr_writer :default_timeout

      # Create a new set of options from a given hash
      #
      # @param [Hash] hash
      # @return [SSHake::ExecutionOptions]
      def from_hash(hash)
        options = new
        options.timeout = hash[:timeout]
        case hash[:sudo]
        when String
          options.sudo_user = hash[:sudo]
        when Hash
          options.sudo_user = hash[:sudo][:user] || 'root'
          options.sudo_password = hash[:sudo][:password]
        when true
          options.sudo_user = 'root'
        end
        # rubocop:disable Style/DoubleNegation
        options.raise_on_error = !!hash[:raise_on_error]
        # rubocop:enable Style/DoubleNegation
        options.stdin = hash[:stdin]
        options.stdout = hash[:stdout]
        options.stderr = hash[:stderr]
        options.file_to_stream = hash[:file_to_stream]
        options.redactions = hash[:redact]
        options.log_output = hash[:log_output]
        options
      end

      # Create a new set of options from a block
      #
      # @return [SSHake::ExecutionOptions]
      def from_block
        options = new
        dsl = ExecutionOptionsDSL.new(options)
        yield dsl
        options
      end

    end

  end
end
