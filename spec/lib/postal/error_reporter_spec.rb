# frozen_string_literal: true

require "rails_helper"

RSpec.describe Postal::ErrorReporter do
  let(:exception) { StandardError.new("Something went wrong") }

  before do
    allow(Sentry).to receive(:capture_exception)
  end

  describe ".report" do
    it "reports the exception to Sentry with the context" do
      described_class.report(exception, server_id: 1)
      expect(Sentry).to have_received(:capture_exception).with(exception, extra: { server_id: 1 })
    end

    context "when AppSignal is not loaded" do
      it "does not raise an error" do
        hide_const("Appsignal")
        expect { described_class.report(exception) }.not_to raise_error
      end
    end

    context "when AppSignal is loaded" do
      let(:appsignal) { class_double("Appsignal", report_error: nil).as_stubbed_const }
      let(:transaction) { double("Appsignal::Transaction", add_tags: nil) }

      before do
        allow(appsignal).to receive(:report_error).and_yield(transaction)
      end

      it "reports the exception to AppSignal with the context as tags" do
        described_class.report(exception, server_id: 1, trace_id: nil)
        expect(appsignal).to have_received(:report_error).with(exception)
        expect(transaction).to have_received(:add_tags).with({ server_id: 1 })
      end
    end
  end
end
