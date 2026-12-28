# frozen_string_literal: true

require "rails_helper"

module MessageDequeuer

  RSpec.describe InitialProcessor do
    let(:server) { create(:server) }
    let(:logger) { TestLogger.new }
    let(:route) { create(:route, server: server) }
    let(:message) { MessageFactory.incoming(server, route: route) }
    let(:queued_message) { create(:queued_message, :locked, message: message) }

    subject(:processor) { described_class.new(queued_message, logger: logger) }

    it "has state when not given any" do
      expect(processor.state).to be_a State
    end

    context "when associated message does not exist" do
      let(:queued_message) { create(:queued_message, :locked, message_id: 12_345) }

      it "logs" do
        processor.process
        expect(logger).to have_logged(/unqueue because backend message has been removed/)
      end

      it "removes from queued message" do
        processor.process
        expect { queued_message.reload }.to raise_error(ActiveRecord::RecordNotFound)
      end
    end

    context "when the queued message is not ready for processing" do
      let(:queued_message) { create(:queued_message, :locked, message: message, retry_after: 1.hour.from_now) }

      it "logs" do
        processor.process
        expect(logger).to have_logged(/skipping because message isn't ready for processing/)
      end

      it "unlocks and keeps the queued message" do
        processor.process
        expect(queued_message.reload).to_not be_locked
      end
    end

    context "when there are no other batchable messages" do
      it "calls the single message processor for the initial message" do
        expect(SingleMessageProcessor).to receive(:process).with(queued_message,
                                                                 logger: logger,
                                                                 state: processor.state)
        processor.process
      end
    end

    context "when there are batchable messages" do
      before do
        @message2 = MessageFactory.incoming(server, route: route)
        @queued_message2 = create(:queued_message, message: @message2)
        @message3 = MessageFactory.incoming(server, route: route)
        @queued_message3 = create(:queued_message, message: @message3)
      end

      context "when postal.batch_queued_messages is enabled" do
        it "calls the single message process for the initial message and all batchable messages" do
          [queued_message, @queued_message2, @queued_message3].each do |msg|
            expect(SingleMessageProcessor).to receive(:process).with(msg,
                                                                     logger: logger,
                                                                     state: processor.state)
          end
          processor.process
        end
      end

      context "when postal.batch_queued_messages is disabled" do
        before do
          allow(Postal::Config.postal).to receive(:batch_queued_messages?) { false }
        end

        it "does not call the single message process more than once" do
          expect(SingleMessageProcessor).to receive(:process).once.with(queued_message,
                                                                        logger: logger,
                                                                        state: processor.state)
          processor.process
        end
      end
    end

    context "when outgoing messages to a throttled recipient domain are batched" do
      let(:domain) { create(:domain, server: server) }
      let(:credential) { create(:credential, server: server) }
      let(:send_result) { SendResult.new { |r| r.type = "Sent" } }
      let(:mocked_sender) { double("SMTPSender", send_message: send_result) }
      let(:message) { MessageFactory.outgoing(server, domain: domain, credential: credential) }
      let(:other_queued_messages) do
        Array.new(3) do
          create(:queued_message, message: MessageFactory.outgoing(server, domain: domain, credential: credential))
        end
      end

      before do
        allow(Postal::Config.postal).to receive(:recipient_domain_throttles)
          .and_return([{ name: "example", domains: ["example.com"], limit: 2, period: 60 }])
        allow(processor.state).to receive(:sender_for).and_return(mocked_sender)
        other_queued_messages
      end

      it "sends as many messages as the window allows" do
        processor.process
        expect(mocked_sender).to have_received(:send_message).twice
      end

      it "removes the messages which were sent from the queue" do
        all_ids = [queued_message.id, *other_queued_messages.map(&:id)]
        expect { processor.process }.to change { QueuedMessage.where(id: all_ids).count }.from(4).to(2)
      end

      it "leaves the other messages in the queue, unlocked and untouched" do
        processor.process
        remaining = QueuedMessage.where(id: other_queued_messages.map(&:id))
        expect(remaining.size).to eq 2
        remaining.each do |remaining_message|
          expect(remaining_message).to have_attributes(locked_by: nil, locked_at: nil, attempts: 0, retry_after: nil)
          expect(remaining_message.message.deliveries).to be_empty
        end
      end

      it "uses up the window" do
        processor.process
        expect(RecipientDomainThrottle.find_by(name: "example").message_count).to eq 2
      end
    end

    context "when an error occurs while finding batchable messages" do
      before do
        allow(queued_message).to receive(:batchable_messages) { 1 / 0 }
      end

      it "unlocks the queued message and raises the error" do
        expect { processor.process }.to raise_error(ZeroDivisionError)
        expect(queued_message.reload).to_not be_locked
      end
    end

    context "when finished" do
      it "notifies the state that processing is complete" do
        expect(processor.state).to receive(:finished)
        processor.process
      end
    end
  end

end
