# frozen_string_literal: true

require "rails_helper"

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
RSpec.describe RecipientDomainThrottle do
  let(:rules) { [{ name: "orange", domains: ["orange.fr", "wanadoo.fr"], limit: 2, period: 60 }] }
  let(:start_time) { Time.utc(2026, 12, 28, 10, 0, 0) }

  before do
    allow(Postal::Config.postal).to receive(:recipient_domain_throttles).and_return(rules)
  end

  around do |example|
    Timecop.freeze(start_time) { example.run }
  end

  def sql_queries(&block)
    queries = []
    ActiveSupport::Notifications.subscribed(-> (*, payload) { queries << payload[:sql] }, "sql.active_record", &block)
    queries
  end

  describe "uniqueness" do
    it "raises when a second row has the same name and ip_address_id" do
      create(:recipient_domain_throttle, name: "orange", ip_address_id: 0)
      expect { create(:recipient_domain_throttle, name: "orange", ip_address_id: 0) }.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it "allows the same name for a different ip_address_id" do
      create(:recipient_domain_throttle, name: "orange", ip_address_id: 0)
      expect { create(:recipient_domain_throttle, name: "orange", ip_address_id: 3) }.not_to raise_error
    end
  end

  describe ".rule_for" do
    let(:rules) do
      [
        { name: "orange", domains: ["orange.fr", "wanadoo.fr"], limit: 2, period: 60 },
        { name: "other", domains: ["wanadoo.fr", "example.com"], limit: 5, period: 10 },
      ]
    end

    it "returns the first rule covering the domain, whatever its case" do
      expect(described_class.rule_for("Wanadoo.FR")[:name]).to eq "orange"
      expect(described_class.rule_for("example.com")[:name]).to eq "other"
    end

    it "ignores a later rule which reuses the name of an earlier one" do
      duplicates = [
        { name: "orange", domains: ["orange.fr"], limit: 60, period: 60 },
        { name: "orange", domains: ["wanadoo.fr"], limit: 1, period: 60 },
      ]
      allow(Postal::Config.postal).to receive(:recipient_domain_throttles).and_return(duplicates)
      expect(described_class.rules.size).to eq 1
      expect(described_class.rule_for("wanadoo.fr")).to be_nil
    end

    it "returns nil for a domain covered by no rule" do
      expect(described_class.rule_for("gmail.com")).to be_nil
      expect(described_class.rule_for(nil)).to be_nil
    end
  end

  context "without any rule" do
    let(:rules) { [] }

    it "grants every claim without any query" do
      results = nil
      queries = sql_queries { results = Array.new(3) { described_class.claim("orange.fr", nil) } }
      expect(results).to eq [true, true, true]
      expect(queries).to be_empty
      expect(described_class.count).to eq 0
    end

    it "returns no saturated group without any query" do
      create(:recipient_domain_throttle, name: "orange", message_count: 100)
      saturated = nil
      queries = sql_queries { saturated = described_class.saturated }
      expect(saturated).to eq []
      expect(queries).to be_empty
    end
  end

  describe ".claim" do
    it "grants a claim to a domain covered by no rule without any query" do
      result = nil
      queries = sql_queries { result = described_class.claim("gmail.com", nil) }
      expect(result).to be true
      expect(queries).to be_empty
    end

    it "grants claims up to the limit and refuses the next one" do
      expect(Array.new(3) { described_class.claim("orange.fr", nil) }).to eq [true, true, false]
      expect(described_class.find_by!(name: "orange", ip_address_id: 0)).to have_attributes(message_count: 2, window_started_at: start_time)
    end

    it "does not change the row when refusing" do
      2.times { described_class.claim("orange.fr", nil) }
      Timecop.freeze(start_time + 30) do
        expect(described_class.claim("orange.fr", nil)).to be false
      end
      expect(described_class.find_by!(name: "orange", ip_address_id: 0)).to have_attributes(message_count: 2, window_started_at: start_time)
    end

    it "shares the counter between the domains of a group, whatever their case" do
      expect(described_class.claim("Orange.FR", nil)).to be true
      expect(described_class.claim("wanadoo.fr", nil)).to be true
      expect(described_class.claim("orange.fr", nil)).to be false
      expect(described_class.count).to eq 1
    end

    it "shares a row between a nil and a 0 IP address and keeps a row for each other IP address" do
      expect(described_class.claim("orange.fr", nil)).to be true
      expect(described_class.claim("orange.fr", 0)).to be true
      expect(described_class.claim("orange.fr", nil)).to be false
      expect(described_class.claim("orange.fr", 3)).to be true
      expect(described_class.order(:ip_address_id).pluck(:ip_address_id, :message_count)).to eq [[0, 2], [3, 1]]
    end

    it "starts a new window once the period has passed" do
      2.times { described_class.claim("orange.fr", nil) }
      Timecop.freeze(start_time + 61) do
        expect(described_class.claim("orange.fr", nil)).to be true
      end
      expect(described_class.find_by!(name: "orange", ip_address_id: 0)).to have_attributes(message_count: 1, window_started_at: start_time + 61)
    end
  end

  describe ".saturated" do
    it "returns nothing while the window has room" do
      described_class.claim("orange.fr", nil)
      expect(described_class.saturated).to eq []
    end

    it "returns the domains of a full group with a nil IP address for row 0" do
      2.times { described_class.claim("orange.fr", nil) }
      expect(described_class.saturated).to eq [[["orange.fr", "wanadoo.fr"], nil]]
    end

    it "returns the IP address of a full group" do
      2.times { described_class.claim("orange.fr", 3) }
      described_class.claim("orange.fr", nil)
      expect(described_class.saturated).to eq [[["orange.fr", "wanadoo.fr"], 3]]
    end

    it "agrees with claim up to the end of the window and from it" do
      2.times { described_class.claim("orange.fr", nil) }

      just_before_end = start_time + Rational(59_999_999, 1_000_000)
      expect(described_class.saturated(now: just_before_end)).to eq [[["orange.fr", "wanadoo.fr"], nil]]
      expect(described_class.claim("orange.fr", nil, now: just_before_end)).to be false

      window_end = start_time + 60
      expect(described_class.saturated(now: window_end)).to eq []
      expect(described_class.claim("orange.fr", nil, now: window_end)).to be true
      expect(described_class.saturated(now: window_end)).to eq []
    end

    it "returns nothing once the window has ended" do
      2.times { described_class.claim("orange.fr", nil) }
      Timecop.freeze(start_time + 61) do
        expect(described_class.saturated).to eq []
      end
    end

    it "ignores a row whose name is not configured anymore" do
      create(:recipient_domain_throttle, name: "yahoo", message_count: 100)
      expect(described_class.saturated).to eq []
    end

    it "leaves out the domains which an earlier rule counts" do
      overlapping = [
        { name: "orange", domains: ["orange.fr"], limit: 10, period: 60 },
        { name: "fr", domains: ["orange.fr", "free.fr"], limit: 1, period: 60 },
      ]
      allow(Postal::Config.postal).to receive(:recipient_domain_throttles).and_return(overlapping)
      expect(described_class.claim("free.fr", nil)).to be true
      expect(described_class.saturated).to eq [[["free.fr"], nil]]
      expect(described_class.claim("orange.fr", nil)).to be true
    end
  end

  describe "concurrent claims" do
    # Each worker needs its own connection, which transactional tests do not allow: the rows are committed
    # and the table is emptied before and after. The model gets a pool large enough for every worker.
    self.use_transactional_tests = false

    let(:rules) { [{ name: "orange", domains: ["orange.fr"], limit: 10, period: 60 }] }

    around do |example|
      described_class.establish_connection(ActiveRecord::Base.connection_db_config.configuration_hash.merge(pool: 25))
      described_class.delete_all
      example.run
    ensure
      described_class.delete_all
      described_class.remove_connection
    end

    # Workers hold their own connection, start together and then wait up to 10ms each, so that some of
    # them arrive while others are creating the row. Returns the connection ID and the result of each claim.
    def claim_in_parallel(count)
      described_class.delete_all
      barrier = Concurrent::CyclicBarrier.new(count)
      threads = Array.new(count) do
        Thread.new do
          described_class.connection_pool.with_connection do |connection|
            connection_id = connection.select_value("SELECT CONNECTION_ID()")
            barrier.wait(10)
            sleep(rand * 0.01)
            [connection_id, described_class.claim("orange.fr", nil)]
          end
        end
      end
      threads.map(&:value)
    end

    it "grants exactly the limit to more workers than the limit when the row does not exist yet" do
      5.times do
        results = claim_in_parallel(20)
        expect(results.map(&:first).uniq.size).to eq 20
        expect(results.count { |_, granted| granted }).to eq 10
        expect(described_class.pluck(:message_count)).to eq [10]
      end
    end

    it "grants every claim to as many workers as the limit when the row does not exist yet" do
      5.times do
        results = claim_in_parallel(10)
        expect(results.map(&:first).uniq.size).to eq 10
        expect(results.map(&:last)).to all(be true)
        expect(described_class.pluck(:message_count)).to eq [10]
      end
    end
  end
end
