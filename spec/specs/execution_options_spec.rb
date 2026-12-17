# frozen_string_literal: true

require 'spec_helper'
require 'sshake/execution_options'

describe SSHake::ExecutionOptions do
  subject(:options) { SSHake::ExecutionOptions.new }

  context '#timeout' do
    it 'should return the default timeout' do
      expect(options.timeout).to eq 60
    end

    it 'should have its own timeout' do
      options.timeout = 30
      expect(options.timeout).to eq 30
    end
  end

  context '.from_hash' do
    it 'should use root when sudo is true' do
      options = SSHake::ExecutionOptions.from_hash(
        sudo: true
      )
      expect(options.sudo_user).to eq 'root'
      expect(options.sudo_password).to be nil
    end

    it 'should allow sudo users and passwords to be provided' do
      options = SSHake::ExecutionOptions.from_hash(
        sudo: { user: 'dave', password: 'llama' }
      )
      expect(options.sudo_user).to eq 'dave'
      expect(options.sudo_password).to eq 'llama'
    end

    it 'should allow timeouts provided' do
      options = SSHake::ExecutionOptions.from_hash(
        timeout: 35
      )
      expect(options.timeout).to eq 35
    end

    it 'should allow raise on error to be provided' do
      options = SSHake::ExecutionOptions.from_hash(
        raise_on_error: true
      )
      expect(options.raise_on_error).to be true
    end

    it 'should allow stdin to be provided' do
      options = SSHake::ExecutionOptions.from_hash(
        stdin: 'hello'
      )
      expect(options.stdin).to eq 'hello'
    end

    it 'should allow stdout to be provided' do
      block = proc { 1 }
      options = SSHake::ExecutionOptions.from_hash(
        stdout: block
      )
      expect(options.stdout).to eq block
    end

    it 'should allow stderr to be provided' do
      block = proc { 1 }
      options = SSHake::ExecutionOptions.from_hash(
        stderr: block
      )
      expect(options.stderr).to eq block
    end

    it 'should have no redactions and log output by default' do
      options = SSHake::ExecutionOptions.from_hash({})
      expect(options.redactions).to eq []
      expect(options.log_output?).to be true
    end

    it 'should allow a value to redact to be provided' do
      options = SSHake::ExecutionOptions.from_hash(redact: 's3cr3t-token')
      expect(options.redactions).to eq ['s3cr3t-token']
    end

    it 'should ignore nil and blank values to redact' do
      options = SSHake::ExecutionOptions.from_hash(redact: ['s3cr3t-token', nil, '', 'other-t0ken'])
      expect(options.redactions).to eq %w[s3cr3t-token other-t0ken]
    end

    it 'should allow output logging to be turned off' do
      options = SSHake::ExecutionOptions.from_hash(log_output: false)
      expect(options.log_output?).to be false
    end
  end

  context '.from_block' do
    it 'should use root when sudo is true' do
      options = SSHake::ExecutionOptions.from_block(&:sudo)
      expect(options.sudo_user).to eq 'root'
      expect(options.sudo_password).to be nil
    end

    it 'should allow sudo users and passwords to be provided' do
      options = SSHake::ExecutionOptions.from_block do |r|
        r.sudo user: 'dave', password: 'llama'
      end
      expect(options.sudo_user).to eq 'dave'
      expect(options.sudo_password).to eq 'llama'
    end

    it 'should allow timeouts provided' do
      options = SSHake::ExecutionOptions.from_block do |r|
        r.timeout 35
      end
      expect(options.timeout).to eq 35
    end

    it 'should allow raise on error to be provided' do
      options = SSHake::ExecutionOptions.from_block(&:raise_on_error)
      expect(options.raise_on_error).to be true
    end

    it 'should allow stdin to be provided' do
      options = SSHake::ExecutionOptions.from_block do |r|
        r.stdin 'hello'
      end
      expect(options.stdin).to eq 'hello'
    end

    it 'should allow stdout to be provided' do
      options = SSHake::ExecutionOptions.from_block do |r|
        r.stdout { 1 }
      end
      expect(options.stdout).to be_a Proc
    end

    it 'should allow stderr to be provided' do
      options = SSHake::ExecutionOptions.from_block do |r|
        r.stderr { 1 }
      end
      expect(options.stderr).to be_a Proc
    end

    it 'should add values to redact each time redact is called' do
      options = SSHake::ExecutionOptions.from_block do |r|
        r.redact 's3cr3t-token'
        r.redact 'other-t0ken', nil
      end
      expect(options.redactions).to eq %w[s3cr3t-token other-t0ken]
    end

    it 'should allow output logging to be turned off' do
      expect(SSHake::ExecutionOptions.from_block(&:dont_log_output).log_output?).to be false
      options = SSHake::ExecutionOptions.from_block { |r| r.log_output false }
      expect(options.log_output?).to be false
      options = SSHake::ExecutionOptions.from_block do |r|
        r.dont_log_output
        r.log_output
      end
      expect(options.log_output?).to be true
    end
  end

  context '#redact' do
    it 'should replace redactions with [FILTERED] in a copy of the value' do
      options = SSHake::ExecutionOptions.from_hash(redact: 's3cr3t-token')
      value = +'echo s3cr3t-token'
      expect(options.redact(value)).to eq 'echo [FILTERED]'
      expect(value).to eq 'echo s3cr3t-token'
    end

    it 'should return an equal copy when there are no redactions' do
      value = +'echo hello'
      expect(options.redact(value)).to eq value
      expect(options.redact(value)).not_to equal value
    end
  end
end
