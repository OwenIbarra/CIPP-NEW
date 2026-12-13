import { useState } from 'react'
import {
  Box,
  Button,
  FormControlLabel,
  Switch,
  Typography,
} from '@mui/material'
import CippButtonCard from '../CippCards/CippButtonCard'
import { ApiGetCall, ApiPostCall } from '../../api/ApiCall'
import { CippApiResults } from '../CippComponents/CippApiResults'

const CippBaselineApprovalSettings = () => {
  const policy = ApiGetCall({
    url: '/api/ListBaselineApprovalPolicy',
    queryKey: 'BaselineApprovalPolicy',
  })
  const save = ApiPostCall({
    relatedQueryKeys: ['BaselineApprovalPolicy', 'ListBaseline*'],
  })
  // null until the switch is touched, so it shows the saved policy.
  const [draft, setDraft] = useState(null)
  const requireApproval = draft ?? policy.data?.requireApproval === true

  const busy = save.isPending || policy.isLoading

  return (
    <CippButtonCard
      title="Baseline Change Approval"
      cardSx={{ display: 'flex', flexDirection: 'column', height: '100%' }}
      CardButton={
        <Box
          sx={{
            display: 'flex',
            gap: 2,
            alignItems: 'center',
            flexWrap: 'wrap',
          }}
        >
          <FormControlLabel
            control={
              <Switch
                checked={requireApproval}
                disabled={busy}
                onChange={(event) => setDraft(event.target.checked)}
              />
            }
            label="Require a second approver for every baseline"
          />
          <Button
            variant="contained"
            size="small"
            disabled={busy}
            onClick={() =>
              save.mutate({
                url: '/api/ExecBaselineApprovalPolicy',
                data: { requireApproval },
              })
            }
          >
            Save
          </Button>
        </Box>
      }
    >
      <Typography variant="body2">
        When this is on, every baseline change is saved as a pending revision.
        Its pilot tenants run it straight away, and it reaches every other
        assigned tenant only after someone other than its author, with the
        Baseline Approval permission, approves it. Individual baselines can also
        require this on their own.
      </Typography>
      <CippApiResults apiObject={save} />
    </CippButtonCard>
  )
}

export default CippBaselineApprovalSettings
