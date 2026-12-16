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
      message = "Failed to execute command: #{utf8(@response.command)} (stderr: #{utf8(@response.stderr)})"
      message += " (exit code: #{@response.exit_code})" unless @response.exit_code.nil?
      message += " (exit signal: #{utf8(@response.exit_signal)})" unless @response.exit_signal.nil?
      message += ' (no exit status)' if @response.exit_code.nil? && @response.exit_signal.nil?
      message
    end

    private

    # Channel output arrives as binary strings, so mixing it with UTF-8 text
    # such as the command can raise Encoding::CompatibilityError.
    def utf8(value)
      value.to_s.dup.force_encoding(Encoding::UTF_8).scrub
    end

  end

end
