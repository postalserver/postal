# frozen_string_literal: true

require "rails_helper"

describe Postal::MessageParser do
  let(:server) { create(:server) }

  it "should not do anything when there are no tracking domains" do
    expect(server.track_domains.size).to eq 0
    message = create_plain_text_message(server, "Hello world!", "test@example.com")
    parser = Postal::MessageParser.new(message)
    expect(parser.actioned?).to be false
    expect(parser.tracked_links).to eq 0
    expect(parser.tracked_images).to eq 0
  end

  {
    "an HTML part" => <<~PART,
      Content-Type: text/html; charset=utf-8

      <html><body><a href="https://github.com/atech/postal">Hello world!</a></body></html>
    PART
    "a multipart/alternative part" => <<~PART
      Content-Type: multipart/alternative; boundary="alternative"

      --alternative
      Content-Type: text/plain; charset=utf-8

      Hello world! https://github.com/atech/postal
      --alternative
      Content-Type: text/html; charset=utf-8

      <html><body><a href="https://github.com/atech/postal">Hello world!</a></body></html>
      --alternative--
    PART
  }.each do |description, signed_part|
    it "should not change S/MIME signed messages with #{description}" do
      message = create_plain_text_message(server, "Hello world!", "test@example.com")
      create(:track_domain, server: server, domain: message.domain)

      raw_message = <<~MESSAGE.gsub("\n", "\r\n")
        From: test@#{message.domain.name}
        To: test@example.com
        Subject: Signed message
        MIME-Version: 1.0
        Content-Type: multipart/signed; protocol="application/pkcs7-signature";
         micalg=sha-256; boundary="signed"

        --signed
        #{signed_part}
        --signed
        Content-Type: application/pkcs7-signature; name="smime.p7s"
        Content-Transfer-Encoding: base64
        Content-Disposition: attachment; filename="smime.p7s"

        MIIBAAYJKoZIhvcNAQcC
        --signed--
      MESSAGE
      allow(message).to receive(:raw_message).and_return(raw_message)

      parser = Postal::MessageParser.new(message)
      expect(parser.actioned?).to be false
      expect(parser.tracked_links).to eq 0
      expect(parser.tracked_images).to eq 0
      expect("#{parser.new_headers}\r\n\r\n#{parser.new_body}").to eq raw_message
    end
  end

  it "should replace links in messages" do
    message = create_plain_text_message(server, "Hello world! http://github.com/atech/postal", "test@example.com")
    create(:track_domain, server: server, domain: message.domain)
    parser = Postal::MessageParser.new(message)
    expect(parser.actioned?).to be true
    expect(parser.new_body).to match(/^Hello world! https:\/\/click\.#{message.domain.name}/)
    expect(parser.tracked_links).to eq 1
  end
end
