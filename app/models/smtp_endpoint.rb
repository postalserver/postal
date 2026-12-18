# frozen_string_literal: true

# == Schema Information
#
# Table name: smtp_endpoints
#
#  id             :integer          not null, primary key
#  disabled_until :datetime
#  error          :text(65535)
#  hostname       :string(255)
#  last_used_at   :datetime
#  name           :string(255)
#  port           :integer
#  ssl_mode       :string(255)
#  uuid           :string(255)
#  created_at     :datetime
#  updated_at     :datetime
#  server_id      :integer
#

class SMTPEndpoint < ApplicationRecord

  include HasUUID

  belongs_to :server
  has_many :routes, as: :endpoint
  has_many :additional_route_endpoints, dependent: :destroy, as: :endpoint

  SSL_MODES = %w[None Auto STARTTLS TLS].freeze

  before_destroy :update_routes

  validates :name, presence: true
  validates :hostname, presence: true, format: /\A[a-z0-9.-]*\z/
  validates :ssl_mode, inclusion: { in: SSL_MODES }
  validates :port, numericality: { only_integer: true, allow_blank: true }

  def description
    "#{name} (#{hostname})"
  end

  def mark_as_used
    update_column(:last_used_at, Time.now)
  end

  def update_routes
    routes.each { |r| r.update(endpoint: nil, mode: "Reject") }
  end

  def to_smtp_client_server
    SMTPClient::Server.new(hostname, port: port || 25, ssl_mode: ssl_mode)
  end

end
