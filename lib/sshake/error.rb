# frozen_string_literal: true

module SSHake

  class Error < StandardError
  end

  class ExecutionError < Error

    def initialize(response)
      @response = response
    end

    attr_reader :response

    def to_s
      message
    end

    def message
      message = "Failed to execute command: #{@response.command} (stderr: #{@response.stderr})"
      message += " (exit code: #{@response.exit_code})" unless @response.exit_code.nil?
      message += " (exit signal: #{@response.exit_signal})" unless @response.exit_signal.nil?
      message += ' (no exit status)' if @response.exit_code.nil? && @response.exit_signal.nil?
      message
    end

  end

end
