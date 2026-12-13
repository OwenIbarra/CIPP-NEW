import { Layout as DashboardLayout } from "../../../../layouts/index";
import { CippIcons } from "../../../../utils/icon-registry"
import CippTablePage from "../../../../components/CippComponents/CippTablePage";
import { Button } from "@mui/material";
import Link from "next/link";
import { useSettings } from "../../../../hooks/use-settings.js";
import ScheduledTaskDetails from "../../../../components/CippComponents/ScheduledTaskDetails";
import { ApiGetCallWithPagination } from "../../../../api/ApiCall";
import { tenantScope } from "../../../../utils/tenant-selection";
import { usePermissions } from "../../../../hooks/use-permissions";

const Page = () => {
  const initialState = useSettings();
  const currentTenant = initialState.currentTenant;
  // Task details live on the scheduler pages, which a Vacation Mode-only role cannot open
  const { checkPermissions } = usePermissions();
  const canViewScheduler = checkPermissions(["CIPP.Scheduler.Read", "CIPP.Scheduler.ReadWrite"]);
  // Action conditions only see their own row, so subscribe to the table's own paginated query
  // (same hook, same key) to find a row's start counterpart; a separate copy of the list went
  // stale against the table's refresh and the action's invalidation
  const vacationTasks = ApiGetCallWithPagination({
    url: "/api/ListVacationMode",
    data: { ...tenantScope(currentTenant) },
    queryKey: `VacationMode-${currentTenant}`,
  });
  const allVacationTasks = (vacationTasks.data?.pages ?? []).flatMap((page) =>
    Array.isArray(page) ? page : page?.Results ?? [],
  );

  // A Remove task's start counterpart is "Add ..." ("Create ..." for travel policies) with the same
  // suffix; forwarding appends " -> target" to the Add name only
  const startPending = (removeRow) => {
    const suffix = removeRow.Name.slice("Remove ".length);
    return allVacationTasks.some((task) => {
      const startSuffix = task.Name?.replace(/^(Add|Create) /, "");
      return (
        startSuffix !== task.Name &&
        (startSuffix === suffix || startSuffix.startsWith(`${suffix} -> `)) &&
        (task.Tenant?.value ?? task.Tenant) === (removeRow.Tenant?.value ?? removeRow.Tenant) &&
        !["Completed", "Failed"].includes(task.TaskState) &&
        new Date(task.ScheduledTime) <= new Date(removeRow.ScheduledTime)
      );
    });
  };

  const actions = [
    {
      label: "View Task Details",
      link: "/cipp/scheduler/task?id=[RowKey]",
      pinned: true,
      icon: <CippIcons.EyeIcon />,
      condition: () => canViewScheduler,
    },
    {
      label: "End Vacation Now",
      type: "POST",
      url: "/api/ExecVacationMode",
      data: { RowKey: "RowKey" },
      confirmText:
        "Run [Name] now? This reverts the vacation change immediately instead of waiting for the end date. Use this when the user is back early.",
      icon: <CippIcons.PlayArrow />,
      multiPost: false,
      // Running the revert before the start task leaves the start change in place with no cleanup
      condition: (row) =>
        vacationTasks.isSuccess &&
        row?.TaskState === "Planned" &&
        row?.Name?.startsWith("Remove ") &&
        !startPending(row),
    },
    {
      label: "Cancel Vacation Mode",
      type: "POST",
      url: "/api/RemoveVacationMode",
      data: { ID: "RowKey" },
      confirmText:
        "Cancel deletes this scheduled task without reverting anything, so the user might remain in vacation mode permanently. If the user is back early, use 'End Vacation Now' on the Remove task instead.",
      icon: <CippIcons.Delete />,
      multiPost: false,
    },
  ];

  const filterList = [
    {
      filterName: "Running",
      value: [{ id: "TaskState", value: "Running" }],
      type: "column",
    },
    {
      filterName: "Planned",
      value: [{ id: "TaskState", value: "Planned" }],
      type: "column",
    },
    {
      filterName: "Failed",
      value: [{ id: "TaskState", value: "Failed" }],
      type: "column",
    },
    {
      filterName: "Completed",
      value: [{ id: "TaskState", value: "Completed" }],
      type: "column",
    },
    {
      filterName: "CA Exclusion",
      value: [{ id: "Name", value: "CA Exclusion" }],
      type: "column",
    },
    {
      filterName: "Location Alerts",
      value: [{ id: "Name", value: "Location Alert Exclusion" }],
      type: "column",
    },
    {
      filterName: "Mailbox Permissions",
      value: [{ id: "Name", value: "Mailbox Vacation" }],
      type: "column",
    },
    {
      filterName: "Mail Forwarding",
      value: [{ id: "Name", value: "Forwarding Vacation" }],
      type: "column",
    },
    {
      filterName: "Out of Office",
      value: [{ id: "Name", value: "OOO Vacation" }],
      type: "column",
    },
    {
      filterName: "Group Membership",
      value: [{ id: "Name", value: "Group Membership Vacation" }],
      type: "column",
    },
  ];

  return (
    <CippTablePage
      cardButton={
        <Button
          component={Link}
          href="/identity/administration/vacation-mode/add"
          startIcon={<CippIcons.EventAvailable />}
        >
          Add Vacation Schedule
        </Button>
      }
      title="Vacation Mode"
      apiUrl="/api/ListVacationMode"
      queryKey={`VacationMode-${currentTenant}`}
      actions={actions}
      simpleColumns={["Tenant", "Name", "Reference", "TaskState", "ScheduledTime", "ExecutedTime"]}
      filters={filterList}
      offCanvas={
        canViewScheduler
          ? {
              children: (extendedData) => (
                <ScheduledTaskDetails data={extendedData} showActions={true} showTitle={false} />
              ),
              size: "xl",
              actions: actions,
            }
          : {
              extendedInfoFields: [
                "Name",
                "Tenant",
                "Reference",
                "TaskState",
                "ScheduledTime",
                "ExecutedTime",
              ],
              actions: actions,
            }
      }
      rowOpen={{
        link: "/cipp/scheduler/task?id=[RowKey]",
        condition: (row) => canViewScheduler && Boolean(row?.RowKey),
      }}
    />
  );
};

Page.getLayout = (page) => <DashboardLayout tenantGroupSupport={true}>{page}</DashboardLayout>;

export default Page;
