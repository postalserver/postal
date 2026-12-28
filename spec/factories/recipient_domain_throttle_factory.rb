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
FactoryBot.define do
  factory :recipient_domain_throttle do
    name { "orange" }
    ip_address_id { 0 }
    message_count { 0 }
    window_started_at { Time.current }
  end
end
