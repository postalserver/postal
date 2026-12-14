# frozen_string_literal: true

require "rails_helper"

RSpec.describe "SessionsController", type: :request do
  let(:user) { create(:user) }

  describe "POST /login with return_to" do
    def login_with(return_to:)
      post "/login", params: {
        email_address: user.email_address,
        password: "passw0rd",
        return_to: return_to
      }
    end

    shared_examples "rejects unsafe return_to" do
      it "does not redirect to the attacker-controlled location" do
        login_with(return_to: unsafe_path)

        expect(response).to have_http_status(:found)
        # Whatever the fallback is, it must be same-origin: a Location that
        # either omits a host or points at our own host. A browser must not
        # end up at attacker.example.
        location = response.location
        expect(location).not_to include("attacker.example")
        # Reject protocol-relative and absolute redirects entirely.
        expect(location).not_to match(%r{\A//})
        expect(location).not_to match(%r{\Ahttps?://attacker})
      end
    end

    context "with a protocol-relative URL (//host)" do
      let(:unsafe_path) { "//attacker.example/phish" }
      include_examples "rejects unsafe return_to"
    end

    context "with a backslash-prefixed URL (/\\host)" do
      let(:unsafe_path) { "/\\attacker.example/phish" }
      include_examples "rejects unsafe return_to"
    end

    context "with an absolute http(s) URL" do
      let(:unsafe_path) { "https://attacker.example/phish" }
      include_examples "rejects unsafe return_to"
    end

    context "with a javascript: URL" do
      let(:unsafe_path) { "javascript:alert(1)" }
      include_examples "rejects unsafe return_to"
    end

    context "with a safe relative path" do
      it "honours the return_to" do
        login_with(return_to: "/org/acme/settings")
        expect(response).to redirect_to("/org/acme/settings")
      end
    end

    context "with no return_to" do
      it "redirects to the default root" do
        post "/login", params: {
          email_address: user.email_address,
          password: "passw0rd"
        }
        expect(response).to have_http_status(:found)
        expect(response.location).not_to match(%r{\A//})
      end
    end
  end

  describe "POST /login rate limit" do
    def attempt(**options)
      post "/login", params: { email_address: user.email_address, password: "passw0rd" }, **options
    end

    it "refuses further attempts after 10 in 3 minutes" do
      10.times do
        attempt
        expect(response).to redirect_to("/")
      end

      expect(User).not_to receive(:authenticate)
      attempt
      expect(response).to redirect_to("/login")
      expect(flash[:alert]).to match(/too many login attempts/i)
    end

    it "allows attempts again once the 3 minutes have passed" do
      11.times { attempt }
      expect(response).to redirect_to("/login")

      Timecop.travel(4.minutes.from_now) do
        attempt
        expect(response).to redirect_to("/")
      end
    end

    it "counts attempts for each IP address on its own" do
      11.times { attempt }
      expect(response).to redirect_to("/login")

      attempt(env: { "REMOTE_ADDR" => "192.0.2.10" })
      expect(response).to redirect_to("/")
    end
  end

  describe "POST /login/reset rate limit" do
    def request_reset
      post "/login/reset", params: { email_address: user.email_address }
    end

    it "stops sending e-mails after 5 requests in 15 minutes" do
      5.times do
        request_reset
        expect(response).to redirect_to("/login")
      end

      expect { request_reset }.not_to(change { ActionMailer::Base.deliveries.size })
      expect(response).to redirect_to("/login/reset")
      expect(flash[:alert]).to match(/too many password reset requests/i)
    end
  end
end
