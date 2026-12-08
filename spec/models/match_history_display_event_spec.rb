###
# Copyright 2016 - 2025 Green River Data Analysis, LLC
#
# License detail: https://github.com/greenriver/boston-cas/blob/production/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe MatchHistoryDisplayEvent, type: :model do
  describe '#contact_display' do
    it 'shows the contact name for ungrouped events' do
      event = instance_double('MatchEvent', contact_name: 'Jane Doe')
      display_event = described_class.new(event: event)

      expect(display_event.contact_display).to eq('Jane Doe')
    end

    it 'shows "Contact Missing" when ungrouped and contact_name is blank' do
      event = instance_double('MatchEvent', contact_name: nil)
      display_event = described_class.new(event: event)

      expect(display_event.contact_display).to eq('Contact Missing')
    end

    it 'shows "1 Contact Notified" when grouped events share one contact' do
      contact = instance_double('Contact', id: 1, name: 'Alice')
      event_one = instance_double('MatchEvent', contact: contact, contact_name: 'Alice')
      event_two = instance_double('MatchEvent', contact: contact, contact_name: 'Alice')
      display_event = described_class.new(event: event_one, events: [event_one, event_two])

      expect(display_event.grouped).to be(true)
      expect(display_event.contact_display).to eq('1 Contact Notified')
    end

    it 'shows "2 Contacts Notified" for multiple contacts' do
      contact_one = instance_double('Contact', id: 1, name: 'Alice')
      contact_two = instance_double('Contact', id: 2, name: 'Bob')
      event_one = instance_double('MatchEvent', contact: contact_one, contact_name: 'Alice')
      event_two = instance_double('MatchEvent', contact: contact_two, contact_name: 'Bob')
      display_event = described_class.new(event: event_one, events: [event_one, event_two])

      expect(display_event.grouped).to be(true)
      expect(display_event.contact_display).to eq('2 Contacts Notified')
    end
  end

  describe '#contact_names' do
    it 'returns unique contact names for grouped events' do
      contact_one = instance_double('Contact', id: 1, name: 'Alice')
      contact_two = instance_double('Contact', id: 2, name: 'Bob')
      event_one = instance_double('MatchEvent', contact: contact_one)
      event_two = instance_double('MatchEvent', contact: contact_two)
      display_event = described_class.new(event: event_one, events: [event_one, event_two])

      expect(display_event.contact_names).to eq(['Alice', 'Bob'])
    end
  end

  describe '#timestamp_tooltip' do
    def event_at(time)
      instance_double('MatchEvents::Base', timestamp: time)
    end

    it 'shows date, time, and zone for an ungrouped event' do
      t = Time.zone.local(2026, 3, 4, 13, 5, 9)
      display_event = described_class.new(event: event_at(t))

      expect(display_event.timestamp_tooltip).to eq("03/04/2026 1:05:09 PM #{t.strftime('%Z')}")
    end

    it 'shows earliest and latest times for a group within one day' do
      early = event_at(Time.zone.local(2026, 3, 4, 13, 5, 9))
      late = event_at(Time.zone.local(2026, 3, 4, 13, 7, 30))
      display_event = described_class.new(event: late, events: [late, early])

      expect(display_event.timestamp_tooltip).to eq("03/04/2026 1:05:09 PM – 1:07:30 PM #{late.timestamp.strftime('%Z')}")
    end

    it 'shows the full date on both sides when a group spans days' do
      early = event_at(Time.zone.local(2026, 3, 4, 23, 59, 50))
      late = event_at(Time.zone.local(2026, 3, 5, 0, 0, 10))
      display_event = described_class.new(event: early, events: [late, early])

      expect(display_event.timestamp_tooltip).to eq(
        "03/04/2026 11:59:50 PM #{early.timestamp.strftime('%Z')} – 03/05/2026 12:00:10 AM #{late.timestamp.strftime('%Z')}",
      )
    end

    it 'shows a single time when grouped events share a timestamp' do
      t = Time.zone.local(2026, 3, 4, 13, 5, 9)
      one = event_at(t)
      two = event_at(t)
      display_event = described_class.new(event: one, events: [one, two])

      expect(display_event.timestamp_tooltip).to eq("03/04/2026 1:05:09 PM #{t.strftime('%Z')}")
    end

    it 'shows a single time when grouped events fall in the same second with different microseconds' do
      t = Time.zone.local(2026, 3, 4, 13, 5, 9)
      one = event_at(t)
      two = event_at(t + 0.25.seconds)
      display_event = described_class.new(event: one, events: [one, two])

      expect(display_event.timestamp_tooltip).to eq("03/04/2026 1:05:09 PM #{t.strftime('%Z')}")
    end

    it 'is nil when the event has no timestamp' do
      display_event = described_class.new(event: event_at(nil))

      expect(display_event.timestamp_tooltip).to be_nil
    end
  end
end
