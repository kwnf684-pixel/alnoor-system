export async function auditorDatabasePanel(client, parent, staff) {
  const { monthlySourcePanel } = await import('./monthly-source-panel.js');
  if (parent.isConnected) monthlySourcePanel(client, parent, staff);
}
