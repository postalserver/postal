# frozen_string_literal: true

require "rails_helper"

module Postal

  RSpec.describe ConfigSchema do
    def build_config(yaml)
      Konfig::Config.build(described_class, sources: [Konfig::Sources::YAML.new(yaml)])
    end

    def throttle_yaml(*entries)
      <<~YAML
        version: 2
        postal:
          recipient_domain_throttles:
        #{entries.map { |e| "    - #{e}" }.join("\n")}
      YAML
    end

    describe "postal.recipient_domain_throttles" do
      it "parses a group of domains with a limit and a period" do
        config = build_config(throttle_yaml("orange:orange.fr+wanadoo.fr:60/60"))

        # Konfig wraps the config in a Hashie::Mash, so the rules are read with
        # either string or symbol keys but only compare equal as string keys.
        expect(config.postal.recipient_domain_throttles.map { |r| r.to_h.deep_symbolize_keys }).to eq [
          { name: "orange", domains: ["orange.fr", "wanadoo.fr"], limit: 60, period: 60 },
        ]
        expect(config.postal.recipient_domain_throttles.first[:domains]).to eq ["orange.fr", "wanadoo.fr"]
      end

      it "parses several groups in the order they are given" do
        config = build_config(throttle_yaml("orange:orange.fr:60/60", "yahoo:yahoo.com+ymail.com:10/10"))
        expect(config.postal.recipient_domain_throttles.map { |r| r[:name] }).to eq %w[orange yahoo]
      end

      it "lowercases domains" do
        config = build_config(throttle_yaml("orange:Orange.FR+WANADOO.fr:60/60"))
        expect(config.postal.recipient_domain_throttles.first[:domains]).to eq ["orange.fr", "wanadoo.fr"]
      end

      it "is an empty list when the key is absent" do
        config = build_config("version: 2\npostal:\n  web_hostname: postal.example.com\n")
        expect(config.postal.recipient_domain_throttles).to eq []
      end

      [
        "orange:orange.fr:0/60",
        "orange:orange.fr:60/0",
        "orange.fr:60/60",
        "orange:a.fr++b.fr:60/60",
        "orange:orange.fr:60",
      ].each do |entry|
        it "raises Konfig::Error while building the config for #{entry}" do
          expect { build_config(throttle_yaml(entry)) }.to raise_error(Konfig::Error)
        end
      end
    end
  end

end
