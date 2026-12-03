// Touchbar Claude Bridge. Touchbar Claude opens these links (pids: a session's Claude process and
// its ancestors, comma-separated):
//   <scheme>://touchbarclaude.bridge/focus?pids=…            show that session's terminal
//   <scheme>://touchbarclaude.bridge/send?pids=…&key=enter   press Enter (or key=esc) in it
// It also writes ~/.claude/claudebar/editor-focus ("<shell pid> <time>") when you switch terminals
// or windows, so the big mascot can follow the terminal you're in.
const vscode = require('vscode');
const fs = require('fs');
const os = require('os');
const path = require('path');

const KEYS = { enter: '\r', esc: '\x1b' };
const focusFile = path.join(os.homedir(), '.claude', 'claudebar', 'editor-focus');

async function findTerminal(pids) {
  for (const terminal of vscode.window.terminals) {
    if (pids.has(await terminal.processId)) return terminal;
  }
  return undefined;
}

async function reportFocus() {
  if (!vscode.window.state.focused) return;
  const terminal = vscode.window.activeTerminal;
  const pid = terminal && await terminal.processId;
  if (!pid) return;
  try {
    fs.mkdirSync(path.dirname(focusFile), { recursive: true });
    fs.writeFileSync(focusFile, `${pid} ${Date.now() / 1000}\n`);
  } catch (_) { /* the bar just won't follow */ }
}

exports.activate = (context) => {
  context.subscriptions.push(
    vscode.window.registerUriHandler({
      async handleUri(uri) {
        const query = new URLSearchParams(uri.query);
        const pids = new Set((query.get('pids') || '').split(',').map(Number).filter(Boolean));
        const terminal = await findTerminal(pids);
        if (!terminal) return;
        if (uri.path === '/focus') {
          terminal.show(false);
        } else if (uri.path === '/send' && KEYS[query.get('key')]) {
          terminal.show(false);
          terminal.sendText(KEYS[query.get('key')], false);
        }
      },
    }),
    vscode.window.onDidChangeActiveTerminal(reportFocus),
    vscode.window.onDidChangeWindowState(reportFocus),
  );
  reportFocus();
};

exports.deactivate = () => {};
