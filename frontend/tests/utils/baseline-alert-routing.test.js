import { describe, it, expect } from 'vitest'
import {
  describeBaselineAlertRouting,
  fromAlertChannelOptions,
  toAlertChannelOptions,
} from '../../src/utils/baseline-alert-routing'

describe('toAlertChannelOptions / fromAlertChannelOptions', () => {
  it('reads the array the API returns and the comma list a stored row carries', () => {
    expect(toAlertChannelOptions(['email', 'psa']).map((o) => o.value)).toEqual(
      ['psa', 'email']
    )
    expect(toAlertChannelOptions('webhook, Email').map((o) => o.value)).toEqual(
      ['email', 'webhook']
    )
  })

  it('treats a missing value as no channels', () => {
    expect(toAlertChannelOptions(undefined)).toEqual([])
    expect(toAlertChannelOptions(null)).toEqual([])
    expect(toAlertChannelOptions('')).toEqual([])
  })

  it('drops unknown channels and round-trips the picker options to plain values', () => {
    const options = toAlertChannelOptions(['sms', 'webhook'])
    expect(options).toEqual([{ label: 'Webhook', value: 'webhook' }])
    expect(fromAlertChannelOptions(options)).toEqual(['webhook'])
  })
})

describe('describeBaselineAlertRouting', () => {
  it('describes the default routing when nothing is set', () => {
    expect(describeBaselineAlertRouting({})).toBe(
      'Alerts go to email to the notification address, the notification webhook and a PSA ticket.'
    )
  })

  it('keeps the original override behaviour when no channels are chosen', () => {
    expect(
      describeBaselineAlertRouting({ alertEmails: 'alerts@northwind.example' })
    ).toBe('Alerts go to email to alerts@northwind.example.')
  })

  it('leaves the PSA out when the channels do', () => {
    expect(
      describeBaselineAlertRouting({
        alertChannels: [
          { label: 'Email', value: 'email' },
          { label: 'Webhook', value: 'webhook' },
        ],
      })
    ).toBe(
      'Alerts go to email to the notification address and the notification webhook.'
    )
  })

  it('uses the custom destinations for the channels chosen', () => {
    expect(
      describeBaselineAlertRouting({
        alertChannels: ['psa', 'webhook'],
        alertEmails: 'alerts@northwind.example',
        alertWebhookUrl: 'https://hooks.example/baseline',
      })
    ).toBe('Alerts go to the custom webhook and a PSA ticket.')
  })

  it('says nothing is sent when alerts are disabled', () => {
    expect(
      describeBaselineAlertRouting({
        disableAlerts: true,
        alertChannels: ['psa'],
      })
    ).toBe('No alerts are sent for this baseline.')
  })
})
