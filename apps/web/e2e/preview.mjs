export default async function serve() {
  process.env.PREVIEW_PORT = '3194';
  const { server } = await import('../preview.mjs');
  if (!server.listening) await new Promise((resolve) => server.once('listening', resolve));
  return () => {
    server.closeAllConnections();
    server.close();
  };
}
