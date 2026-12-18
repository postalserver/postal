# frozen_string_literal: true

module Postal
  module MessageDB
    class SuppressionList

      def initialize(database)
        @database = database
      end

      def add(type, address, options = {})
        keep_until = (options[:days] || Postal::Config.postal.default_suppression_list_automatic_removal_days).days.from_now.to_f
        if existing = @database.select("suppressions", where: { type: type, address: address }, limit: 1).first
          reason = options[:reason] || existing["reason"]
          @database.update("suppressions", { reason: reason, keep_until: keep_until }, where: { id: existing["id"] })
        else
          @database.insert("suppressions", { type: type, address: address, reason: options[:reason], timestamp: Time.now.to_f, keep_until: keep_until })
        end
        true
      end

      def get(type, address)
        @database.select("suppressions", where: { type: type, address: address, keep_until: { greater_than_or_equal_to: Time.now.to_f } }, limit: 1).first
      end

      def all_with_pagination(page, query = nil)
        options = { order: :timestamp, direction: "desc" }
        if (query = query.to_s.strip).present?
          like = "%#{query.gsub(/[\\%_]/) { |char| "\\#{char}" }}%"
          options[:where] = { address: { like: like } }
        end
        @database.select_with_pagination(:suppressions, page, options)
      end

      def remove(type, address)
        @database.delete("suppressions", where: { type: type, address: address }).positive?
      end

      def prune
        @database.delete("suppressions", where: { keep_until: { less_than: Time.now.to_f } }) || 0
      end

    end
  end
end
