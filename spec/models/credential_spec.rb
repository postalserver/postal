# frozen_string_literal: true

require "rails_helper"

describe Credential do
  subject(:credential) { build(:credential, from_addresses: from_addresses) }

  let(:from_addresses) { nil }

  describe "from_addresses" do
    context "when given addresses separated by lines, spaces and commas" do
      let(:from_addresses) { " Alerts@Example.com\r\n*@example.org, alerts@example.com\n" }

      it "stores them one per line in lower case without duplicates" do
        credential.save!
        expect(credential.from_addresses).to eq "alerts@example.com\n*@example.org"
      end
    end

    context "when given nothing but white space" do
      let(:from_addresses) { " \n " }

      it "stores nothing" do
        credential.save!
        expect(credential.from_addresses).to be nil
      end
    end

    ["alerts", "@example.com", "*", "a*@example.com", "<alerts@example.com>", "alerts@*"].each do |value|
      context "when given #{value}" do
        let(:from_addresses) { "ok@example.com\n#{value}" }

        it "is not valid" do
          expect(credential).not_to be_valid
          expect(credential.errors[:from_addresses]).to be_present
        end
      end
    end
  end

  describe "#permits_from?" do
    context "when no addresses have been set" do
      it "permits anything" do
        expect(credential.permits_from?("anyone@example.com")).to be true
        expect(credential.permits_from?(nil)).to be true
      end
    end

    context "when an address has been set" do
      let(:from_addresses) { "alerts@example.com" }

      it "permits that address however it is written" do
        expect(credential.permits_from?("alerts@example.com")).to be true
        expect(credential.permits_from?("Alerts <ALERTS@Example.com>")).to be true
        expect(credential.permits_from?(["Alerts, Inc <alerts@example.com>"])).to be true
      end

      it "does not permit another address" do
        expect(credential.permits_from?("billing@example.com")).to be false
        expect(credential.permits_from?("alerts@example.org")).to be false
        expect(credential.permits_from?('"alerts@example.com" <billing@example.com>')).to be false
      end

      it "does not permit a list which includes another address" do
        expect(credential.permits_from?("billing@example.com, <alerts@example.com>")).to be false
        expect(credential.permits_from?(["alerts@example.com", "billing@example.com"])).to be false
      end

      it "does not permit a value with no address in it" do
        expect(credential.permits_from?(nil)).to be false
        expect(credential.permits_from?("")).to be false
        expect(credential.permits_from?("not an address")).to be false
      end
    end

    context "when a domain has been set" do
      let(:from_addresses) { "*@example.com" }

      it "permits any address at that domain only" do
        expect(credential.permits_from?("billing@example.com")).to be true
        expect(credential.permits_from?("billing@sub.example.com")).to be false
        expect(credential.permits_from?("billing@example.org")).to be false
      end
    end
  end
end
