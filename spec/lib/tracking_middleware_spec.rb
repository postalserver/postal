# frozen_string_literal: true

require "rails_helper"
require "rack/test"

RSpec.describe TrackingMiddleware do
  include Rack::Test::Methods

  let(:inner_app) { ->(_env) { [200, {}, ["inner"]] } }
  let(:app) { described_class.new(inner_app) }

  let(:server) { create(:server) }
  let(:message) do
    MessageFactory.incoming(server) do |_msg, mail|
      mail.html_part = Mail::Part.new do
        content_type "text/html; charset=UTF-8"
        body "<html><body>hi</body></html>"
      end
    end
  end

  def track_headers
    { "HTTP_X_POSTAL_TRACK_HOST" => "1" }
  end

  describe "GET /img/:server_token/:message_token (open tracking pixel)" do
    before do
      get "/img/#{server.token}/#{message.token}", {}, track_headers
    end

    it "returns the tracking pixel PNG" do
      expect(last_response.status).to eq 200
      expect(last_response.headers["Content-Type"]).to eq "image/png"
      expect(last_response.body.bytesize).to be > 0
    end

    it "records a load for the message" do
      # Re-fetch the message so loads are read fresh from the DB.
      reloaded = server.message_db.message(message.id)
      expect(reloaded.loads.size).to eq 1
    end

    context "when the user agent is longer than the database allows" do
      let(:message) { MessageFactory.incoming(server) }

      it "records a load with a truncated user agent" do
        get "/img/#{server.token}/#{message.token}", {}, track_headers.merge("HTTP_USER_AGENT" => "a" * 300)

        reloaded = server.message_db.message(message.id)
        expect(reloaded.loads.map(&:user_agent)).to include("a" * 255)
      end
    end
  end

  describe "GET /:server_token/:link_token (click tracking)" do
    let(:url) { "https://example.com/welcome" }
    let(:link_token) { message.create_link(url) }

    def click(user_agent)
      get "/#{server.token}/#{link_token}", {}, track_headers.merge("HTTP_USER_AGENT" => user_agent)
    end

    def recorded_user_agents
      server.message_db.message(message.id).clicks.map(&:user_agent)
    end

    it "records the click and redirects to the URL" do
      click("Mozilla/5.0")
      expect(last_response.status).to eq 307
      expect(last_response.headers["Location"]).to eq url
      expect(recorded_user_agents).to eq ["Mozilla/5.0"]
    end

    it "truncates a user agent which is longer than the database allows" do
      click("a" * 300)
      expect(last_response.status).to eq 307
      expect(last_response.headers["Location"]).to eq url
      expect(recorded_user_agents).to eq ["a" * 255]
    end

    it "does not split multi-byte characters when truncating" do
      click(("é" * 300).b)
      expect(last_response.status).to eq 307
      expect(recorded_user_agents).to eq ["é" * 255]
    end

    it "replaces invalid UTF-8 in the user agent" do
      click("Mozilla \xE4".b)
      expect(last_response.status).to eq 307
      expect(recorded_user_agents).to eq ["Mozilla \uFFFD"]
    end
  end

  describe "GET /img/:server_token/:message_token?src=<url> (image proxy)" do
    let(:attacker_url) { "http://internal.example.com/secret" }

    before do
      stub_request(:get, attacker_url).to_return(status: 200, body: "internal-secret")
    end

    it "does not fetch the URL and returns 400" do
      get "/img/#{server.token}/#{message.token}", { src: attacker_url }, track_headers

      expect(last_response.status).to eq 400
      expect(WebMock).not_to have_requested(:get, attacker_url)
    end

    it "does not fetch the URL even when the message token is invalid" do
      get "/img/#{server.token}/nonexistent", { src: attacker_url }, track_headers

      expect(WebMock).not_to have_requested(:get, attacker_url)
    end
  end

  describe "when the track-host header is missing" do
    it "passes the request through to the inner app untouched" do
      get "/img/#{server.token}/#{message.token}"
      expect(last_response.body).to eq "inner"
    end
  end
end
