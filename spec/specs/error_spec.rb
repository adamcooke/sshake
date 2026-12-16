# frozen_string_literal: true

require 'spec_helper'
require 'sshake/error'
require 'sshake/response'

describe SSHake::ExecutionError do
  let(:response) do
    response = SSHake::Response.new
    response.command = 'deploy --token s3cr3t-token'
    response.stderr = 'bad token s3cr3t-token'
    response.exit_code = 3
    response
  end

  it 'includes the command and stderr in its message' do
    expect(described_class.new(response).message).to eq(
      'Failed to execute command: deploy --token s3cr3t-token (stderr: bad token s3cr3t-token) (exit code: 3)'
    )
  end

  it 'redacts the command and stderr in its message but not the response' do
    error = described_class.new(response, redactions: ['s3cr3t-token'])
    expect(error.message).to eq(
      'Failed to execute command: deploy --token [FILTERED] (stderr: bad token [FILTERED]) (exit code: 3)'
    )
    expect(error.to_s).to eq error.message
    expect(error.response.command).to eq 'deploy --token s3cr3t-token'
    expect(error.response.stderr).to eq 'bad token s3cr3t-token'
  end
end
