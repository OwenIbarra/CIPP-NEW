// Mirrors Send-CIPPBaselineAlertDigest: no channels keeps the original routing, where the
// baseline's own email or webhook replaces the global notification settings and skips the PSA.
export const BASELINE_ALERT_CHANNELS = [
  { label: 'PSA ticket', value: 'psa' },
  { label: 'Email', value: 'email' },
  { label: 'Webhook', value: 'webhook' },
]

const channelValue = (entry) =>
  entry && typeof entry === 'object' ? entry.value : entry

export const toAlertChannelOptions = (channels) => {
  const values = new Set(
    (Array.isArray(channels)
      ? channels
      : channels
        ? String(channels).split(',')
        : []
    ).map((entry) =>
      String(channelValue(entry) ?? '')
        .trim()
        .toLowerCase()
    )
  )
  return BASELINE_ALERT_CHANNELS.filter((option) => values.has(option.value))
}

export const fromAlertChannelOptions = (options) =>
  toAlertChannelOptions(options).map((option) => option.value)

export const describeBaselineAlertRouting = ({
  alertChannels,
  alertEmails,
  alertWebhookUrl,
  disableAlerts,
} = {}) => {
  if (disableAlerts) {
    return 'No alerts are sent for this baseline.'
  }
  const channels = fromAlertChannelOptions(alertChannels)
  const email = String(alertEmails ?? '').trim()
  const webhook = String(alertWebhookUrl ?? '').trim()
  const emailTarget = email
    ? `email to ${email}`
    : 'email to the notification address'
  const webhookTarget = webhook
    ? 'the custom webhook'
    : 'the notification webhook'

  let targets
  if (channels.length === 0) {
    targets =
      email || webhook
        ? [email && emailTarget, webhook && webhookTarget].filter(Boolean)
        : [emailTarget, webhookTarget, 'a PSA ticket']
  } else {
    targets = [
      channels.includes('email') && emailTarget,
      channels.includes('webhook') && webhookTarget,
      channels.includes('psa') && 'a PSA ticket',
    ].filter(Boolean)
  }
  const list =
    targets.length > 1
      ? `${targets.slice(0, -1).join(', ')} and ${targets[targets.length - 1]}`
      : targets[0]
  return `Alerts go to ${list}.`
}
