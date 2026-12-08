export async function auditorDatabasePanel(client, parent) {
  const { monthlySourcePanel } = await import('./monthly-source-panel.js');
  if (parent.isConnected) monthlySourcePanel(client, parent);
}
