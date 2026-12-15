# frozen_string_literal: true

require "rails_helper"

describe Postal::MessageDB::SuppressionList do
  context "when provisioned" do
    let(:server) { create(:server) }
    subject(:suppression_list) { server.message_db.suppression_list }

    before do
      suppression_list.add(:recipient, "alice@example.com", reason: "bounced")
      suppression_list.add(:recipient, "bob@other.example.com", reason: "bounced")
      suppression_list.add(:recipient, "carol_smith@example.com", reason: "too many hard fails")
    end

    describe "#all_with_pagination" do
      it "returns all suppressions without a query" do
        expect(suppression_list.all_with_pagination(1)[:total]).to eq 3
      end

      it "returns all suppressions with a blank query" do
        expect(suppression_list.all_with_pagination(1, "  ")[:total]).to eq 3
      end

      it "finds a suppression by exact email address" do
        result = suppression_list.all_with_pagination(1, "alice@example.com")
        expect(result[:total]).to eq 1
        expect(result[:records].first["address"]).to eq "alice@example.com"
      end

      it "matches a substring case-insensitively" do
        expect(suppression_list.all_with_pagination(1, "EXAMPLE.COM")[:total]).to eq 3

        result = suppression_list.all_with_pagination(1, "OTHER")
        expect(result[:total]).to eq 1
        expect(result[:records].first["address"]).to eq "bob@other.example.com"
      end

      it "treats % and _ in the query as literal characters, not wildcards" do
        result = suppression_list.all_with_pagination(1, "_")
        expect(result[:records].map { |r| r["address"] }).to eq ["carol_smith@example.com"]

        expect(suppression_list.all_with_pagination(1, "%")[:total]).to eq 0
      end
    end
  end
end
