import React from 'react'
import { describe, it, expect } from 'vitest'
import { screen, waitFor } from '@testing-library/react'
import { useForm } from 'react-hook-form'
import { renderWithProviders } from '../../test-utils'
import CippBaselineStandardItem from '../../../src/components/CippBaselines/CippBaselineStandardItem'

const standard = {
  name: 'DisableInactiveApps',
  label: 'Disable inactive enterprise applications',
  cat: 'Entra (AAD) Standards',
  impact: 'Medium Impact',
  helpText:
    'Disables enterprise applications that have not signed in for a number of days.',
  tag: [],
  recommendedBy: [],
  requiredCapabilities: [],
  variables: {},
}

const Harness = ({ config, startExpanded = true }) => {
  const formControl = useForm({ mode: 'onBlur' })
  const [expanded, setExpanded] = React.useState(startExpanded)
  return (
    <CippBaselineStandardItem
      standard={standard}
      instanceId="DisableInactiveApps"
      savedConfig={config}
      formControl={formControl}
      expanded={expanded}
      onToggle={() => setExpanded((prev) => !prev)}
      onRemove={() => {}}
    />
  )
}

const titleInput = () =>
  screen
    .queryAllByRole('textbox')
    .find(
      (input) =>
        input.closest('.MuiFormControl-root')?.querySelector('label')
          ?.textContent === 'Custom alert title (optional)'
    )

describe('CippBaselineStandardItem custom alert title', () => {
  it('seeds the saved title and flags it on the summary row', async () => {
    renderWithProviders(
      <Harness
        config={{
          standard: 'DisableInactiveApps',
          instance: 'DisableInactiveApps',
          variables: {},
          alertEnabled: true,
          alertTitle: 'Enterprise apps not used in 365 days',
        }}
      />
    )

    await waitFor(() =>
      expect(titleInput()?.value).toBe('Enterprise apps not used in 365 days')
    )
    expect(screen.getByText('Custom alert title')).toBeInTheDocument()
  })

  it('shows the default title as the placeholder when none is set', async () => {
    renderWithProviders(
      <Harness
        config={{
          standard: 'DisableInactiveApps',
          variables: {},
          alertEnabled: true,
        }}
      />
    )

    await waitFor(() => expect(titleInput()).toBeDefined())
    expect(titleInput().value).toBe('')
    expect(titleInput().placeholder).toBe(
      'Baseline change detected: Disable inactive enterprise applications'
    )
    expect(screen.queryByText('Custom alert title')).toBeNull()
  })

  it('hides the title field when the standard sends no alerts', async () => {
    const { default: userEvent } = await import('@testing-library/user-event')
    const user = userEvent.setup()
    renderWithProviders(
      <Harness
        config={{
          standard: 'DisableInactiveApps',
          variables: {},
          alertEnabled: false,
          alertOnRemediate: false,
          alertTitle: 'Unused',
        }}
        startExpanded={false}
      />
    )

    await waitFor(() =>
      expect(screen.getByText('Alerts muted')).toBeInTheDocument()
    )
    await user.click(
      screen.getByText('Disable inactive enterprise applications')
    )
    await waitFor(() =>
      expect(screen.getByText('Alert on new deviation')).toBeInTheDocument()
    )
    expect(titleInput()).toBeUndefined()
    expect(screen.queryByText('Custom alert title')).toBeNull()
  })
})
