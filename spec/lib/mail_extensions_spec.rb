# frozen_string_literal: true

require "rails_helper"

describe Mail::Message do
  describe "#decoded" do
    it "decodes an empty text part that has a charset" do
      mail = Mail.new(<<~MESSAGE.gsub("\n", "\r\n"))
        From: sender@example.com
        To: rcpt@example.com
        Subject: Empty text part
        MIME-Version: 1.0
        Content-Type: multipart/alternative; boundary="boundary"

        --boundary
        Content-Type: text/plain; charset="utf-8"
        Content-Transfer-Encoding: 8bit


        --boundary
        Content-Type: text/html; charset="utf-8"
        Content-Transfer-Encoding: 8bit

        <p>Hello world</p>
        --boundary--
      MESSAGE

      expect(mail.text_part.decoded).to eq ""
      expect(mail.html_part.decoded).to eq "<p>Hello world</p>"
    end
  end
end
