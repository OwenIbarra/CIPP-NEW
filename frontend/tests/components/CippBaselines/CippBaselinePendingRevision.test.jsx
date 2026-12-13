import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen } from '@testing-library/react'
import { renderWithProviders } from '../../test-utils'
import { usePermissions } from '../../../src/hooks/use-permissions'

vi.mock('../../../src/api/ApiCall', async () =>
  (await import('../../mocks/api-call')).apiCallMock()
)
vi.mock('../../../src/hooks/use-permissions', () => ({
  usePermissions: vi.fn(),
}))
import { api, getResult } from '../../mocks/api-call'
import CippBaselinePendingRevision from '../../../src/components/CippBaselines/CippBaselinePendingRevision'

const stage = (days) => ({
  name: 'Default',
  standardsConfig: [
    {
      standard: 'DisableGuests',
      instance: 'DisableGuests',
      variables: { days },
      remediateEnabled: true,
      alertEnabled: true,
    },
  ],
})

const baseline = (overrides = {}) => ({
  GUID: 'bl-1',
  templateName: 'Security',
  approvalRequired: true,
  stages: [stage(30)],
  pendingRevision: {
    proposedBy: 'author@example',
    proposedAt: 1797000000,
    pilotTenants: ['fabrikam.example'],
    stale: false,
    template: { templateName: 'Security', stages: [stage(7)] },
  },
  ...overrides,
})

const signedInAs = (user) => {
  api.get = getResult({ data: { clientPrincipal: { userDetails: user } } })
}

describe('CippBaselinePendingRevision', () => {
  beforeEach(() => {
    usePermissions.mockReturnValue({
      userPermissions: [
        'Tenant.Baselines.ReadWrite',
        'Tenant.BaselineApproval.ReadWrite',
      ],
      userRoles: [],
      isAuthenticated: true,
    })
  })

  it('shows who proposed it, the pilot tenants and the change against the approved revision', () => {
    signedInAs('approver@example')
    renderWithProviders(
      <CippBaselinePendingRevision
        baseline={baseline()}
        catalogByName={{ DisableGuests: { label: 'Disable guests' } }}
      />
    )
    expect(screen.getByText(/Proposed by author@example/)).toBeInTheDocument()
    expect(screen.getByText('fabrikam.example')).toBeInTheDocument()
    expect(screen.getByText('Disable guests: days')).toBeInTheDocument()
    expect(screen.getByText('30')).toBeInTheDocument()
    expect(screen.getByText('7')).toBeInTheDocument()
  })

  it('lets a second user approve', () => {
    signedInAs('approver@example')
    renderWithProviders(<CippBaselinePendingRevision baseline={baseline()} />)
    expect(
      screen.getByRole('button', { name: 'Approve and promote' })
    ).toBeEnabled()
    expect(
      screen.queryByRole('button', { name: 'Promote to all tenants' })
    ).not.toBeInTheDocument()
  })

  it('stops the author approving their own revision', () => {
    signedInAs('Author@Example')
    renderWithProviders(<CippBaselinePendingRevision baseline={baseline()} />)
    expect(
      screen.getByRole('button', { name: 'Approve and promote' })
    ).toBeDisabled()
    expect(
      screen.getByText(/You proposed it, so you cannot approve it yourself/)
    ).toBeInTheDocument()
  })

  it('offers a plain promote when the baseline needs no approval', () => {
    signedInAs('author@example')
    renderWithProviders(
      <CippBaselinePendingRevision
        baseline={baseline({ approvalRequired: false })}
      />
    )
    expect(
      screen.getByRole('button', { name: 'Promote to all tenants' })
    ).toBeEnabled()
    expect(
      screen.queryByRole('button', { name: 'Approve and promote' })
    ).not.toBeInTheDocument()
  })

  it('renders nothing without a pending revision', () => {
    signedInAs('author@example')
    const { container } = renderWithProviders(
      <CippBaselinePendingRevision
        baseline={baseline({ pendingRevision: null })}
      />
    )
    expect(container).toBeEmptyDOMElement()
  })
})
