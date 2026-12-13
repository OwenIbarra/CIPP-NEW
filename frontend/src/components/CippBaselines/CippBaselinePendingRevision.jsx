import { useState } from 'react'
import {
  Alert,
  Box,
  Card,
  CardContent,
  CardHeader,
  Chip,
  Divider,
  Stack,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableRow,
  Typography,
} from '@mui/material'
import { CippIcons } from '../../utils/icon-registry'
import { PermissionButton } from '../../utils/permissions'
import { CippApiDialog } from '../CippComponents/CippApiDialog'
import { useDialog } from '../../hooks/use-dialog'
import { ApiGetCall } from '../../api/ApiCall'
import { parseCippDate } from '../../utils/parse-cipp-date'
import { diffBaselineRevisions } from '../../utils/baseline-revision-diff'

const changeColours = { added: 'success', removed: 'error', changed: 'warning' }

// A baseline's pending revision: who proposed it, where it runs, what it changes against the
// approved revision, and the promote / approve / discard actions.
const CippBaselinePendingRevision = ({
  baseline,
  catalogByName = {},
  onChanged,
}) => {
  const pending = baseline?.pendingRevision
  const dialog = useDialog()
  const [action, setAction] = useState(null)
  const me = ApiGetCall({ url: '/api/me', queryKey: 'authmecipp' })
  if (!pending) return null

  const currentUser = me.data?.clientPrincipal?.userDetails
  const isAuthor =
    !!currentUser &&
    currentUser.toLowerCase() === String(pending.proposedBy ?? '').toLowerCase()
  const pilots = Array.isArray(pending.pilotTenants)
    ? pending.pilotTenants
    : pending.pilotTenants
      ? [pending.pilotTenants]
      : []
  const changes = diffBaselineRevisions(
    baseline,
    pending.template,
    (name) => catalogByName[name]?.label ?? name
  )
  const open = (next) => {
    setAction(next)
    dialog.handleOpen()
  }
  const actions = {
    promote: {
      title: 'Promote to all tenants',
      url: '/api/ExecBaselineRevision',
      data: { ID: baseline.GUID, Action: 'Promote' },
      confirmText: `Promote this revision of ${baseline.templateName}? Every assigned tenant gets it on the next run.`,
    },
    approve: {
      title: 'Approve and promote',
      url: '/api/ExecApproveBaselineRevision',
      data: { ID: baseline.GUID },
      confirmText: `Approve the revision ${pending.proposedBy} proposed for ${baseline.templateName}? Every assigned tenant gets it on the next run, and your approval is recorded in the logbook.`,
    },
    discard: {
      title: 'Discard pending revision',
      url: '/api/ExecBaselineRevision',
      data: { ID: baseline.GUID, Action: 'Discard' },
      confirmText: `Discard this revision of ${baseline.templateName}? Pilot tenants go back to the approved revision on the next run.`,
    },
  }
  const current = action ? actions[action] : null

  return (
    <Card variant="outlined" sx={{ borderColor: 'warning.main' }}>
      <CardHeader
        title="Pending revision"
        subheader={`Proposed by ${pending.proposedBy} on ${parseCippDate(pending.proposedAt).toLocaleString()}`}
        action={
          <Stack
            direction="row"
            spacing={1}
            sx={{ flexWrap: 'wrap' }}
            useFlexGap
          >
            {baseline.approvalRequired ? (
              <PermissionButton
                requiredPermissions={['Tenant.BaselineApproval.ReadWrite']}
                variant="contained"
                color="primary"
                startIcon={<CippIcons.Check />}
                disabled={isAuthor}
                title={
                  isAuthor
                    ? 'You proposed this revision, so a different user has to approve it.'
                    : undefined
                }
                onClick={() => open('approve')}
              >
                Approve and promote
              </PermissionButton>
            ) : (
              <PermissionButton
                requiredPermissions={['Tenant.Baselines.ReadWrite']}
                variant="contained"
                color="primary"
                startIcon={<CippIcons.PlayArrow />}
                onClick={() => open('promote')}
              >
                Promote to all tenants
              </PermissionButton>
            )}
            <PermissionButton
              requiredPermissions={['Tenant.Baselines.ReadWrite']}
              variant="outlined"
              color="error"
              startIcon={<CippIcons.Delete />}
              onClick={() => open('discard')}
            >
              Discard
            </PermissionButton>
          </Stack>
        }
      />
      <Divider />
      <CardContent>
        <Stack spacing={2}>
          <Typography variant="body2">
            {pilots.length > 0
              ? 'These pilot tenants run this revision now. Every other assigned tenant keeps the approved revision until it is promoted.'
              : 'No pilot tenants are set on the approved baseline, so this revision runs nowhere until it is promoted.'}
          </Typography>
          {pilots.length > 0 && (
            <Box sx={{ display: 'flex', gap: 1, flexWrap: 'wrap' }}>
              {pilots.map((tenant) => (
                <Chip key={tenant} size="small" label={tenant} />
              ))}
            </Box>
          )}
          {baseline.approvalRequired && (
            <Alert severity="info">
              This baseline needs a second approver: someone other than{' '}
              {pending.proposedBy} with the Baseline Approval permission has to
              approve it.
              {isAuthor
                ? ' You proposed it, so you cannot approve it yourself.'
                : ''}
            </Alert>
          )}
          {pending.stale && (
            <Alert severity="warning">
              The baseline was changed after this revision was proposed.
              Promoting it replaces those changes with this revision.
            </Alert>
          )}
          <Typography variant="subtitle2">
            Changes against the approved revision
          </Typography>
          {changes.length === 0 ? (
            <Typography variant="body2" color="text.secondary">
              No differences from the approved revision.
            </Typography>
          ) : (
            <Table size="small">
              <TableHead>
                <TableRow>
                  <TableCell>Where</TableCell>
                  <TableCell>Setting</TableCell>
                  <TableCell>Change</TableCell>
                  <TableCell>Approved</TableCell>
                  <TableCell>Pending</TableCell>
                </TableRow>
              </TableHead>
              <TableBody>
                {changes.map((change, index) => (
                  <TableRow key={`${change.area}-${change.item}-${index}`}>
                    <TableCell>{change.area}</TableCell>
                    <TableCell>{change.item}</TableCell>
                    <TableCell>
                      <Chip
                        size="small"
                        variant="outlined"
                        color={changeColours[change.change]}
                        label={change.change}
                      />
                    </TableCell>
                    <TableCell>{change.before ?? ''}</TableCell>
                    <TableCell>{change.after ?? ''}</TableCell>
                  </TableRow>
                ))}
              </TableBody>
            </Table>
          )}
        </Stack>
      </CardContent>
      {current && (
        <CippApiDialog
          createDialog={dialog}
          title={current.title}
          api={{
            url: current.url,
            type: 'POST',
            confirmText: current.confirmText,
            customDataformatter: () => current.data,
            onSuccess: onChanged,
          }}
          row={{}}
          relatedQueryKeys={['ListBaseline*']}
        />
      )}
    </Card>
  )
}

export default CippBaselinePendingRevision
