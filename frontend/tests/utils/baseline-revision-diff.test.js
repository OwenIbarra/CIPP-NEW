import { describe, it, expect } from 'vitest'
import {
  describeValue,
  diffBaselineRevisions,
} from '../../src/utils/baseline-revision-diff'

const config = (instance, variables = {}, flags = {}) => ({
  standard: instance.split('#')[0],
  instance,
  variables,
  remediateEnabled: false,
  alertEnabled: true,
  alertOnRemediate: false,
  ...flags,
})

const approved = {
  templateName: 'Security',
  description: '',
  assignments: [
    { label: 'Northwind', value: 'northwind.example', type: 'Tenant' },
  ],
  exclusions: [],
  pilotTenants: [{ label: 'Pilot', value: 'grp-1', type: 'Group' }],
  requireApproval: true,
  alertEmails: '',
  alertWebhookUrl: '',
  disableAlerts: false,
  disableScheduledRuns: false,
  stages: [
    {
      name: 'Default',
      standardsConfig: [
        config('DisableGuests', { days: 30 }),
        config('AuditLog'),
      ],
    },
  ],
}

describe('diffBaselineRevisions', () => {
  it('reports nothing when there is no pending revision', () => {
    expect(diffBaselineRevisions(approved, null)).toEqual([])
  })

  it('reports nothing for an identical revision, ignoring wrapper and key order', () => {
    const pending = {
      ...approved,
      assignments: [
        { value: 'northwind.example', label: 'Northwind (northwind.example)' },
      ],
      stages: [
        {
          name: 'Default',
          standardsConfig: [
            config('AuditLog'),
            config('DisableGuests', { days: '30' }),
          ],
        },
      ],
    }
    expect(diffBaselineRevisions(approved, pending)).toEqual([])
  })

  it('lists changed settings, variables and actions with before and after', () => {
    const pending = {
      ...approved,
      templateName: 'Security v2',
      stages: [
        {
          name: 'Default',
          standardsConfig: [
            config('DisableGuests', { days: 7 }, { remediateEnabled: true }),
            config('AuditLog'),
          ],
        },
      ],
    }
    const labels = { DisableGuests: 'Disable guests' }
    expect(
      diffBaselineRevisions(approved, pending, (name) => labels[name] ?? name)
    ).toEqual([
      {
        area: 'Baseline settings',
        item: 'Name',
        change: 'changed',
        before: 'Security',
        after: 'Security v2',
      },
      {
        area: 'Stage 1: Default',
        item: 'Disable guests: days',
        change: 'changed',
        before: '30',
        after: '7',
      },
      {
        area: 'Stage 1: Default',
        item: 'Disable guests: Remediate',
        change: 'changed',
        before: 'Off',
        after: 'On',
      },
    ])
  })

  it('lists added and removed standards and stages', () => {
    const pending = {
      ...approved,
      stages: [
        {
          name: 'Default',
          standardsConfig: [
            config('DisableGuests', { days: 30 }),
            config('SafeLinks#abc'),
          ],
        },
        { name: 'Wide', standardsConfig: [config('Branding')] },
      ],
    }
    expect(diffBaselineRevisions(approved, pending)).toEqual([
      { area: 'Stage 1: Default', item: 'SafeLinks', change: 'added' },
      { area: 'Stage 1: Default', item: 'AuditLog', change: 'removed' },
      { area: 'Stage 2: Wide', item: 'Stage', change: 'added', after: 'Wide' },
      { area: 'Stage 2: Wide', item: 'Branding', change: 'added' },
    ])
    expect(diffBaselineRevisions(pending, approved)).toContainEqual({
      area: 'Stage 2: Wide',
      item: 'Stage',
      change: 'removed',
      before: 'Wide',
    })
  })

  it('treats a whole new baseline as every setting and standard added', () => {
    const changes = diffBaselineRevisions(null, approved)
    expect(
      changes
        .filter((change) => change.change === 'added')
        .map((change) => change.item)
    ).toEqual(['Stage', 'DisableGuests', 'AuditLog'])
  })
})

describe('describeValue', () => {
  it('renders plain-language values', () => {
    expect(describeValue(true)).toBe('On')
    expect(describeValue(undefined)).toBe('Not set')
    expect(describeValue([])).toBe('None')
    expect(describeValue([{ label: 'Pilot', value: 'grp-1' }])).toBe('Pilot')
    expect(describeValue({ b: 1, a: 2 })).toBe('{"a":2,"b":1}')
  })
})
