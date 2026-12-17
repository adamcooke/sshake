# frozen_string_literal: true

module SSHake
  # Replaces secret values in strings that sshake logs, raises or records.
  module Redaction

    FILTERED = '[FILTERED]'

    class << self

      # Turn the given values into a list of secrets, ignoring nil and blank
      # values so that an unset secret doesn't redact everything.
      #
      # @param [Object, Array<Object>, nil] values
      # @return [Array<String>]
      def normalize(values)
        Array(values).compact.map(&:to_s).reject(&:empty?).uniq
      end

      # Return a copy of value with every secret replaced by FILTERED. Values
      # that aren't Strings are returned as they are. The given value is never
      # modified, and a String value always gives a new String. Matching is
      # on bytes and FILTERED is ASCII, so values should use an
      # ASCII-compatible encoding.
      #
      # @param [Object] value
      # @param [Array<String>] secrets
      # @return [Object]
      def redact(value, secrets)
        return value unless value.is_a?(String)

        pattern = pattern_for(secrets)
        return value.dup if pattern.nil?

        # Match on bytes so no value or secret, whatever its encoding or
        # however invalid, can raise.
        value.b.gsub(pattern, FILTERED).force_encoding(value.encoding)
      end

      private

      # A single pattern, longest first, so a replacement is never scanned
      # again within one pass and a secret containing another is replaced
      # whole. Redacting an already redacted value again can only replace
      # more, so it never reveals a secret. Each secret's "\r"-stripped form
      # is included as sshake strips "\r" from stderr. Secrets are made binary
      # first so that no String operation depends on their encoding.
      def pattern_for(secrets)
        secrets = normalize(secrets).map(&:b)
        secrets = (secrets + secrets.map { |s| s.delete("\r") }).reject(&:empty?)
        return nil if secrets.empty?

        Regexp.union(secrets.uniq.sort_by { |s| -s.bytesize })
      end

    end

  end
end
