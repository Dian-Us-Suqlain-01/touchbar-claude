// Touchbar Claude opens <scheme>://touchbarclaude.bridge/focus?pids=<claude pid>,<its ancestors>
// when you tap a session's buddy. Show the integrated terminal whose shell is one of those pids.
const vscode = require('vscode');

exports.activate = (context) => {
  context.subscriptions.push(vscode.window.registerUriHandler({
    async handleUri(uri) {
      if (uri.path !== '/focus') return;
      const pids = new Set((new URLSearchParams(uri.query).get('pids') || '')
        .split(',').map(Number).filter(Boolean));
      for (const terminal of vscode.window.terminals) {
        if (pids.has(await terminal.processId)) { terminal.show(false); return; }
      }
    }
  }));
};

exports.deactivate = () => {};
