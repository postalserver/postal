# frozen_string_literal: true

# == Schema Information
#
# Table name: credentials
#
#  id             :integer          not null, primary key
#  server_id      :integer
#  key            :string(255)
#  type           :string(255)
#  name           :string(255)
#  options        :text(65535)
#  last_used_at   :datetime
#  created_at     :datetime
#  updated_at     :datetime
#  hold           :boolean          default(FALSE)
#  uuid           :string(255)
#  from_addresses :text(65535)
#

class Credential < ApplicationRecord

  include HasUUID

  belongs_to :server

  TYPES = %w[SMTP API SMTP-IP].freeze
  FROM_ADDRESS_FORMAT = /\A(\*|[^@\s*<>]+)@[^@\s*<>]+\z/

  validates :key, presence: true, uniqueness: { case_sensitive: false }
  validates :type, inclusion: { in: TYPES }
  validates :name, presence: true
  validate :validate_key_cannot_be_changed
  validate :validate_key_for_smtp_ip
  validate :validate_from_addresses

  serialize :options, type: Hash

  before_validation :generate_key
  before_validation :tidy_from_addresses

  def generate_key
    return if type == "SMTP-IP"
    return if persisted?

    self.key = SecureRandom.alphanumeric(24)
  end

  def to_param
    uuid
  end

  def use
    update_column(:last_used_at, Time.now)
  end

  def usage_type
    if last_used_at.nil?
      "Unused"
    elsif last_used_at < 1.year.ago
      "Inactive"
    elsif last_used_at < 6.months.ago
      "Dormant"
    elsif last_used_at < 1.month.ago
      "Quiet"
    else
      "Active"
    end
  end

  # The addresses which mail can be sent from when using this credential. Each
  # one is either a full address or every address at a domain (*@example.com).
  # When there are none, any address which the server accepts can be used.
  #
  # @return [Array<String>]
  def from_address_list
    from_addresses.to_s.split(/[\s,]+/).compact_blank.map(&:downcase)
  end

  # Can this credential be used to send a message with the given From header?
  # Every address in the header has to be one which is allowed.
  #
  # @param values [String, Array<String>] the value(s) of the From header
  # @return [Boolean]
  def permits_from?(values)
    allowed = from_address_list
    return true if allowed.empty?

    addresses = Array(values).flat_map { |value| Mail::AddressList.new(value.to_s).addresses }
    addresses = addresses.select { |address| address.domain.present? }
    return false if addresses.empty?

    addresses.all? do |address|
      allowed.include?(address.address.downcase) || allowed.include?("*@#{address.domain.downcase}")
    end
  rescue Mail::Field::ParseError
    false
  end

  def to_smtp_plain
    Base64.encode64("\0XX\0#{key}").strip
  end

  def ipaddr
    return unless type == "SMTP-IP"

    @ipaddr ||= IPAddr.new(key)
  rescue IPAddr::InvalidAddressError
    nil
  end

  private

  def tidy_from_addresses
    self.from_addresses = from_address_list.uniq.join("\n").presence
  end

  def validate_from_addresses
    invalid = from_address_list.grep_v(FROM_ADDRESS_FORMAT)
    return if invalid.empty?

    errors.add :from_addresses, "must be e-mail addresses or domains in the form *@example.com (#{invalid.first} is not)"
  end

  def validate_key_cannot_be_changed
    return if new_record?
    return unless key_changed?
    return if type == "SMTP-IP"

    errors.add :key, "cannot be changed"
  end

  def validate_key_for_smtp_ip
    return unless type == "SMTP-IP"

    IPAddr.new(key.to_s)
  rescue IPAddr::InvalidAddressError
    errors.add :key, "must be a valid IPv4 or IPv6 address"
  end

end
