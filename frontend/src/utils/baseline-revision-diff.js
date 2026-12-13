// Compares a baseline's approved revision with its pending revision (both shaped as
// ListBaselines returns them) and lists what promoting the pending one would change.

const asArray = (value) =>
  Array.isArray(value) ? value : value == null ? [] : [value]

const unwrap = (value) =>
  value &&
  typeof value === 'object' &&
  !Array.isArray(value) &&
  'value' in value
    ? value.value
    : value

// Stable text for a value, so key order and {label, value} wrappers never show as a change.
export const describeValue = (value) => {
  if (value === undefined || value === null || value === '') return 'Not set'
  if (typeof value === 'boolean') return value ? 'On' : 'Off'
  if (Array.isArray(value)) {
    if (value.length === 0) return 'None'
    return value
      .map((item) =>
        item && typeof item === 'object' && 'value' in item
          ? String(item.label ?? item.value)
          : describeValue(item)
      )
      .join(', ')
  }
  if (typeof value === 'object') {
    if ('value' in value) return String(value.label ?? value.value)
    return JSON.stringify(
      Object.fromEntries(
        Object.keys(value)
          .sort()
          .map((key) => [key, value[key]])
      )
    )
  }
  return String(value)
}

const sameValue = (a, b) => {
  const normalize = (value) =>
    Array.isArray(value)
      ? value.map(unwrap).map(String).sort().join('|')
      : describeValue(unwrap(value))
  return normalize(a) === normalize(b)
}

const settingFields = [
  { key: 'templateName', label: 'Name' },
  { key: 'description', label: 'Description' },
  { key: 'assignments', label: 'Assigned tenants' },
  { key: 'exclusions', label: 'Excluded tenants' },
  { key: 'pilotTenants', label: 'Pilot tenants' },
  { key: 'requireApproval', label: 'Require a second approver' },
  { key: 'alertEmails', label: 'Alert email addresses' },
  { key: 'alertWebhookUrl', label: 'Alert webhook' },
  { key: 'disableAlerts', label: 'Alerts disabled' },
  { key: 'disableScheduledRuns', label: 'Scheduled runs disabled' },
]

const actionFields = [
  { key: 'remediateEnabled', label: 'Remediate' },
  { key: 'alertEnabled', label: 'Alert' },
  { key: 'alertOnRemediate', label: 'Alert on remediation' },
]

const configsByInstance = (stage) =>
  Object.fromEntries(
    asArray(stage?.standardsConfig).map((config) => [
      config.instance ?? config.standard,
      config,
    ])
  )

/**
 * @returns {Array<{ area: string, item: string, change: 'added'|'removed'|'changed', before?: string, after?: string }>}
 */
export const diffBaselineRevisions = (
  approved,
  pending,
  standardLabel = (name) => name
) => {
  if (!pending) return []
  const changes = []
  const before = approved ?? {}

  for (const field of settingFields) {
    if (!sameValue(before[field.key], pending[field.key])) {
      changes.push({
        area: 'Baseline settings',
        item: field.label,
        change: 'changed',
        before: describeValue(before[field.key]),
        after: describeValue(pending[field.key]),
      })
    }
  }

  const oldStages = asArray(before.stages)
  const newStages = asArray(pending.stages)
  const stageCount = Math.max(oldStages.length, newStages.length)
  for (let index = 0; index < stageCount; index += 1) {
    const oldStage = oldStages[index]
    const newStage = newStages[index]
    const area = `Stage ${index + 1}: ${newStage?.name ?? oldStage?.name ?? ''}`
    if (!newStage) {
      changes.push({
        area,
        item: 'Stage',
        change: 'removed',
        before: oldStage.name,
      })
      continue
    }
    if (!oldStage) {
      changes.push({
        area,
        item: 'Stage',
        change: 'added',
        after: newStage.name,
      })
    } else if (oldStage.name !== newStage.name) {
      changes.push({
        area,
        item: 'Stage name',
        change: 'changed',
        before: oldStage.name,
        after: newStage.name,
      })
    }
    const oldConfigs = configsByInstance(oldStage)
    const newConfigs = configsByInstance(newStage)
    const label = (instance) => standardLabel(instance.split('#')[0])
    for (const [instance, config] of Object.entries(newConfigs)) {
      const previous = oldConfigs[instance]
      if (!previous) {
        changes.push({ area, item: label(instance), change: 'added' })
        continue
      }
      const variableKeys = new Set([
        ...Object.keys(previous.variables ?? {}),
        ...Object.keys(config.variables ?? {}),
      ])
      for (const key of [...variableKeys].sort()) {
        const was = previous.variables?.[key]
        const now = config.variables?.[key]
        if (!sameValue(was, now)) {
          changes.push({
            area,
            item: `${label(instance)}: ${key}`,
            change: 'changed',
            before: describeValue(was),
            after: describeValue(now),
          })
        }
      }
      for (const field of actionFields) {
        if (Boolean(previous[field.key]) !== Boolean(config[field.key])) {
          changes.push({
            area,
            item: `${label(instance)}: ${field.label}`,
            change: 'changed',
            before: describeValue(Boolean(previous[field.key])),
            after: describeValue(Boolean(config[field.key])),
          })
        }
      }
    }
    for (const instance of Object.keys(oldConfigs)) {
      if (!newConfigs[instance])
        changes.push({ area, item: label(instance), change: 'removed' })
    }
  }
  return changes
}
