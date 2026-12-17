# frozen_string_literal: true

require 'sshake/redaction'

module SSHake

  class Error < StandardError
  end

  class ExecutionError < Error

    # @param [SSHake::Response] response
    # @param [Array<String>] redactions values to replace with [FILTERED] in
    #   the message; the response itself is not changed
    def initialize(response, redactions: [])
      @response = response
      @redactions = redactions
    end

    attr_reader :response

    def to_s
      message
    end

    def message
      "Failed to execute command: #{Redaction.redact(@response.command, @redactions)} " \
        "(stderr: #{Redaction.redact(@response.stderr, @redactions)}) (exit code: #{@response.exit_code})"
    end

  end

end
