# frozen_string_literal: true

require 'sshake/response'

module SSHake
  module Mock
    class Command

      def initialize(matcher, &block)
        @matcher = matcher
        @block = block
      end

      def match(command)
        command = command.to_s
        case @matcher
        when String
          @matcher == command ? [] : nil
        when Regexp
          if match = command.match(/\A#{@matcher}\z/)
            match.captures
          end
        end
      end

      # Mocked commands succeed unless the block says otherwise, so the exit
      # code starts at 0. When the block sets an exit signal and leaves the
      # exit code at 0 (or sets it to 0 explicitly), the exit code becomes nil
      # to match a real response for a command ended by a signal.
      def make_response(environment)
        response = SSHake::Response.new
        response.exit_code = 0
        response.start_time = Time.now
        @block&.call(response, environment)
        response.exit_code = nil if response.exit_signal && response.exit_code&.zero?
        response.finish_time = Time.now
        response
      end

    end
  end
end
