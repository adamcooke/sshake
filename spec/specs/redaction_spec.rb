# frozen_string_literal: true

require 'spec_helper'
require 'sshake/redaction'

describe SSHake::Redaction do
  context '.normalize' do
    it 'ignores nil and blank values and removes duplicates' do
      expect(described_class.normalize(['tok', nil, '', :tok, 'tok', 42])).to eq %w[tok 42]
    end

    it 'accepts a single value or nil' do
      expect(described_class.normalize('tok')).to eq ['tok']
      expect(described_class.normalize(nil)).to eq []
    end
  end

  context '.redact' do
    it 'replaces every secret with [FILTERED]' do
      expect(described_class.redact('a s3cr3t b s3cr3t', ['s3cr3t'])).to eq 'a [FILTERED] b [FILTERED]'
    end

    it 'replaces the longest of overlapping secrets whole' do
      expect(described_class.redact('x abcdef y abc', %w[abc abcdef])).to eq 'x [FILTERED] y [FILTERED]'
    end

    it 'does not replace inside a replacement' do
      expect(described_class.redact('a FILTER b', %w[FILTER])).to eq 'a [FILTERED] b'
    end

    it 'ignores nil and blank secrets' do
      expect(described_class.redact('unchanged', [nil, ''])).to eq 'unchanged'
    end

    it "replaces a secret's form without carriage returns" do
      expect(described_class.redact("first\nsecond", ["first\r\nsecond"])).to eq '[FILTERED]'
    end

    it 'handles binary values with a non-ASCII secret' do
      value = "\xFF\xFEpäss\xFF".b
      result = described_class.redact(value, ['päss'])
      expect(result).to eq "\xFF\xFE[FILTERED]\xFF".b
      expect(result.encoding).to eq Encoding::ASCII_8BIT
    end

    it 'keeps the encoding of the value' do
      result = described_class.redact('café päss', ['päss'])
      expect(result).to eq 'café [FILTERED]'
      expect(result.encoding).to eq Encoding::UTF_8
    end

    it 'returns a new String without changing the given one' do
      value = +'a s3cr3t'
      expect(described_class.redact(value, ['s3cr3t'])).not_to equal value
      expect(value).to eq 'a s3cr3t'

      frozen = 'plain'
      copy = described_class.redact(frozen, [])
      expect(copy).to eq 'plain'
      expect(copy).not_to equal frozen
      expect(copy).not_to be_frozen
    end

    context 'with secrets that are not valid UTF-8 text' do
      invalid_utf8 = "k\xFFey".dup.force_encoding(Encoding::UTF_8)
      utf16 = 'k3y'.encode(Encoding::UTF_16LE)

      { 'invalid UTF-8' => invalid_utf8, 'UTF-16LE' => utf16 }.each do |name, secret|
        it "matches the bytes of the #{name} secret without raising" do
          expect(described_class.redact('plain text', [secret])).to eq 'plain text'
          expect(described_class.redact("a #{secret.b} b".b, [secret])).to eq 'a [FILTERED] b'.b
        end
      end
    end

    %w[E FILTER D\]].each do |secret|
      it "gives the same result when run again with a secret (#{secret}) inside the marker" do
        once = described_class.redact("a #{secret} b", [secret])
        expect(once).to eq 'a [FILTERED] b'
        expect(described_class.redact(once, [secret])).to eq once
      end
    end

    it 'returns values that are not Strings as they are' do
      expect(described_class.redact(nil, ['tok'])).to be nil
      expect(described_class.redact(42, ['42'])).to eq 42
    end
  end
end
