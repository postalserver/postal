# frozen_string_literal: true

module Postal
  module Helpers

    def self.strip_name_from_address(address)
      return nil if address.nil?

      address.gsub(/.*</, "").gsub(/>.*/, "").gsub(/\(.+?\)/, "").strip
    end

    # Return a user agent which can be stored in the user_agent columns of a message
    # database. They are limited to 255 characters and only accept valid UTF-8.
    def self.user_agent_for_database(user_agent)
      return nil if user_agent.nil?

      user_agent.dup.force_encoding(Encoding::UTF_8).scrub[0, 255]
    end

  end
end
