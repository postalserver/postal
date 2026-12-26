# frozen_string_literal: true

require "rails_helper"

describe Postal::MessageInspectors::SpamAssassin do
  let(:server) { create(:server) }
  let(:message) { MessageFactory.incoming(server) }
  let(:response) do
    header = <<~RESPONSE
      SPAMD/1.1 0 EX_OK
      Spam: False ; 1.5 / 5.0

       pts rule name              description
      ---- ---------------------- --------------------------------------------------
    RESPONSE
    header.b + rules.b
  end
  let(:socket) { instance_double(TCPSocket, write: nil, close_write: nil, close: nil, read: response) }

  before do
    allow(Postal::Config.spamd).to receive(:enabled?).and_return(true)
    allow(TCPSocket).to receive(:new).with(Postal::Config.spamd.host, Postal::Config.spamd.port).and_return(socket)
  end

  describe "#inspect_message" do
    context "when a description is valid UTF-8" do
      let(:rules) { " 1.5 HTML_MESSAGE           BODY: Nachricht enthält HTML\n                            in der Nachricht\n" }

      it "stores the spam check with the description unchanged" do
        message.inspect_message
        expect(message.spam_checks).to match [
          hash_including("code" => "HTML_MESSAGE", "score" => 1.5, "description" => "BODY: Nachricht enthält HTML in der Nachricht"),
        ]
      end
    end

    context "when a description is not valid UTF-8" do
      let(:rules) { " 1.5 HTML_MESSAGE           BODY: Nachricht enth\xE4lt HTML\n                            f\xFCr Nachrichten\n" }

      it "stores the spam check with the invalid bytes replaced" do
        message.inspect_message
        expect(message.spam_checks).to match [
          hash_including("code" => "HTML_MESSAGE", "score" => 1.5, "description" => "BODY: Nachricht enth\uFFFDlt HTML f\uFFFDr Nachrichten"),
        ]
      end
    end
  end
end
