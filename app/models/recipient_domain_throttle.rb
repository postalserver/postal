# frozen_string_literal: true

# == Schema Information
#
# Table name: recipient_domain_throttles
#
#  id                :bigint           not null, primary key
#  message_count     :integer          default(0), not null
#  name              :string(50)       not null
#  window_started_at :datetime         not null
#  ip_address_id     :integer          default(0), not null
#
# Indexes
#
#  index_recipient_domain_throttles_on_name_and_ip_address_id  (name,ip_address_id) UNIQUE
#

class RecipientDomainThrottle < ApplicationRecord

  # A window is full while it has not ended and its count has reached the limit. claim and saturated
  # must share this predicate: a message refused by claim but not skipped by the dequeue query would be
  # picked up again straight away.
  FULL_WINDOW = "window_started_at > :cutoff AND message_count >= :limit"

  class << self

    # Return the configured throttle rules. Rules are keyed on their name, so when two rules share a
    # name only the first one is kept: claim and saturated must agree on a single limit per counter.
    #
    # @return [Array<Hash>] rules with :name, :domains, :limit and :period
    def rules
      Array(Postal::Config.postal.recipient_domain_throttles).uniq { |rule| rule[:name] }
    end

    # Return the first rule which covers the given recipient domain.
    #
    # @param domain [String, nil]
    # @return [Hash, nil]
    def rule_for(domain)
      domain = domain.to_s.downcase
      rules.find { |rule| rule[:domains].include?(domain) }
    end

    # Take a place in the current window of the rule which covers the given recipient domain, for the
    # given IP address. Rows are keyed on ip_address_id 0 when there is no IP address.
    #
    # @param domain [String, nil] the recipient domain
    # @param ip_address_id [Integer, nil] the sending IP address
    # @param now [Time]
    # @return [Boolean] true if a place was taken or if no rule covers the domain, false if the window is full
    def claim(domain, ip_address_id, now: Time.current)
      rule = rule_for(domain)
      return true if rule.nil?

      ip_address_id ||= 0
      return true if take_place(rule, ip_address_id, now)

      # Nothing was updated, either because the window is full or because the row does not exist yet.
      # Only a full window is a refusal: a row created by another worker since the update is not.
      return false if where(name: rule[:name], ip_address_id: ip_address_id).where(FULL_WINDOW, window_binds(rule, now)).exists?

      begin
        insert({ name: rule[:name], ip_address_id: ip_address_id, message_count: 0, window_started_at: now })
      rescue ActiveRecord::Deadlocked
        # Concurrent inserts of the same key can deadlock; whichever insert won has created the row.
      end
      take_place(rule, ip_address_id, now)
    end

    # Return the domain groups and IP addresses whose window is full.
    #
    # @param now [Time]
    # @return [Array<Array(Array<String>, Integer)>] pairs of domains and IP address ID (nil when there is no IP address)
    def saturated(now: Time.current)
      rules = self.rules
      return [] if rules.empty?

      conditions = rules.map do |rule|
        sanitize_sql_array(["(name = :name AND #{FULL_WINDOW})", window_binds(rule, now).merge(name: rule[:name])])
      end

      where(conditions.join(" OR ")).pluck(:name, :ip_address_id).filter_map do |name, ip_address_id|
        rule = rules.find { |r| r[:name] == name }
        # Only the domains counted by this rule: a domain listed in an earlier rule is counted there.
        domains = rule[:domains].select { |domain| rules.find { |r| r[:domains].include?(domain) }.equal?(rule) }
        next if domains.empty?

        [domains, ip_address_id.zero? ? nil : ip_address_id]
      end
    end

    private

    # message_count is assigned before window_started_at: assignments are evaluated from left to right
    # and the first one must see the window_started_at of the window being replaced. With the FOUND_ROWS
    # flag the update returns the matched rows, which is the same here as every matched row changes.
    def take_place(rule, ip_address_id, now)
      binds = window_binds(rule, now).merge(now: now)
      assignments = "message_count = IF(window_started_at <= :cutoff, 1, message_count + 1), " \
                    "window_started_at = IF(window_started_at <= :cutoff, :now, window_started_at)"
      where(name: rule[:name], ip_address_id: ip_address_id).where("NOT (#{FULL_WINDOW})", binds).update_all([assignments, binds]) == 1
    end

    def window_binds(rule, now)
      { cutoff: now - rule[:period], limit: rule[:limit] }
    end

  end

end
