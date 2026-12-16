# frozen_string_literal: true

require 'spec_helper'
require 'sshake/response'

describe SSHake::Response do
  subject(:response) { SSHake::Response.new }

  context '#success?' do
    it 'is false when no exit status has been set' do
      expect(response.exit_code).to be_nil
      expect(response.success?).to be false
    end

    it 'is true when the exit code is 0' do
      response.exit_code = 0
      expect(response.success?).to be true
    end

    it 'is false when the exit code is not 0' do
      response.exit_code = 1
      expect(response.success?).to be false
    end

    it 'is false when there is an exit signal' do
      response.exit_signal = 'KILL'
      expect(response.success?).to be false
    end

    it 'is false when there is an exit signal and the exit code is 0' do
      response.exit_code = 0
      response.exit_signal = 'KILL'
      expect(response.success?).to be false
    end
  end

  context '#timeout!' do
    it 'marks the response as timed out and not successful' do
      expect(response.timeout?).to be false
      response.timeout!
      expect(response.timeout?).to be true
      expect(response.exit_code).to eq(-255)
      expect(response.success?).to be false
    end
  end
end
