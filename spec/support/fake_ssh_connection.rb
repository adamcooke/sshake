# frozen_string_literal: true

require 'net/ssh'

module SSHakeSpecSupport
  # An offline stand-in for Net::SSH::Connection::Session that drives a real
  # Net::SSH::Connection::Channel through a scripted exchange. Each step is a
  # lambda that receives the channel and plays one server-side event.
  #
  # This avoids requiring net/ssh/test, which permanently patches net-ssh
  # classes and would affect other specs running in the same process.
  class FakeSSHConnection

    attr_reader :channels, :options, :logger, :sent

    def initialize(remote_steps)
      @remote_steps = remote_steps
      @channels = {}
      @options = {}
      @logger = nil
      @sent = []
    end

    def open_channel(type = 'session', &on_confirm)
      channel = Net::SSH::Connection::Channel.new(self, type, 0, &on_confirm)
      @channels[0] = channel
      @steps = [
        -> (ch) { ch.do_open_confirmation(1, 0x200000, 0x8000) },
        lambda(&:do_success),
        *@remote_steps,
        lambda do |ch|
          ch.remote_closed!
          ch.close
          ch.process
          ch.do_close
        end
      ]
      channel
    end

    def send_message(message)
      @sent << message
    end

    def loop
      while yield
        step = @steps.shift
        raise 'Scripted SSH exchange exhausted' if step.nil?

        step.call(@channels[0])
        @channels[0]&.process
      end
    end

    def shutdown!
    end

    def cleanup_channel(channel)
      @channels.delete(channel.local_id)
    end

    # The channel messages sent to the server, as [message type, request type]
    # pairs. The request type is only set for channel requests.
    def sent_message_types
      @sent.map do |message|
        buffer = Net::SSH::Buffer.new(message.to_s)
        type = buffer.read_byte
        buffer.read_long
        request = buffer.read_string if type == Net::SSH::Connection::Constants::CHANNEL_REQUEST
        [type, request]
      end
    end

    class << self

      def exit_status(code)
        lambda do |ch|
          ch.do_request('exit-status', false, Net::SSH::Buffer.from(:long, code))
        end
      end

      def exit_signal(name, core_dumped: false, error_message: '', language: '')
        payload = Net::SSH::Buffer.from(:string, name, :bool, core_dumped, :string, error_message, :string, language)
        raw_exit_signal(payload)
      end

      def raw_exit_signal(payload)
        lambda do |ch|
          ch.do_request('exit-signal', false, payload)
        end
      end

    end

  end
end
