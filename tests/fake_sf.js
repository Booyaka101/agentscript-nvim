// Test stub standing in for `sf`: replays output captured from a real org
// (tests/fixtures/sf) and appends {args, cwd, pid} to $FAKE_SF_LOG.
// $FAKE_SF_MODE picks the validate outcome: pass, fail, fail-nodata (the same
// failure without data.errors), unicode, noorg, unknown, hang, noisy (a pass
// after a line of other output), and expired for preview send.
// $FAKE_SF_DELAY holds every command but `version` back that many ms.
const fs = require('fs');
const path = require('path');

const args = process.argv.slice(2);
const fixtures = path.join(__dirname, 'fixtures', 'sf');
const log = process.env.FAKE_SF_LOG;
const entries = log && fs.existsSync(log) ? fs.readFileSync(log, 'utf8').split('\n').filter(Boolean) : [];
if (log) fs.appendFileSync(log, JSON.stringify({ args, cwd: process.cwd(), pid: process.pid }) + '\n');

function replay(name, edit) {
  const envelope = JSON.parse(fs.readFileSync(path.join(fixtures, name + '.json'), 'utf8'));
  if (edit) edit(envelope);
  process.stdout.write(JSON.stringify(envelope, null, 2) + '\n');
  process.exitCode = envelope.status;
}

const mode = process.env.FAKE_SF_MODE || 'pass';
const sub = args.slice(0, 3).join(' ');
const sub4 = args.slice(0, 4).join(' ');

function flagValue(flag) {
  const idx = args.indexOf(flag);
  return idx >= 0 ? args[idx + 1] : undefined;
}

function main() {
  if (args[0] === '--version') {
    const v = JSON.parse(fs.readFileSync(path.join(fixtures, 'version.json'), 'utf8'));
    process.stdout.write(`${v.cliVersion} ${v.architecture} ${v.nodeVersion}\n`);
  } else if (args.includes('--help')) {
    process.stdout.write('Validate an authoring bundle.\n');
  } else if (mode === 'hang') {
    setTimeout(() => {}, 600000);
  } else if (mode === 'unknown') {
    process.stderr.write(fs.readFileSync(path.join(fixtures, 'unknown-command.stderr.txt'), 'utf8'));
    process.exitCode = 127;
  } else if (mode === 'noorg') {
    replay('no-default-org');
  } else if (sub === 'agent validate authoring-bundle') {
    if (mode === 'noisy') process.stdout.write('Warning: {config} is deprecated\n');
    if (mode === 'fail-nodata') replay('validate-fail', (e) => delete e.data);
    else replay({ pass: 'validate-pass', noisy: 'validate-pass', fail: 'validate-fail', unicode: 'validate-unicode' }[mode]);
  } else if (sub === 'agent publish authoring-bundle') {
    if (mode === 'fail-nodata') {
      replay('publish-fail', (e) => delete e.data);
    } else if (mode === 'fail-soft') {
      replay('publish-pass', (e) => {
        e.result = { success: false, errors: ['Publish rejected by org'] };
      });
    } else if (mode === 'fail') {
      replay('publish-fail');
    } else {
      const skip = args.includes('--skip-retrieve');
      replay('publish-pass', (e) => {
        if (skip) {
          e.result.retrievedComponents = [];
          e.result.summary.retrieved = 0;
        }
      });
    }
  } else if (sub === 'agent mcp list') {
    replay('mcp-list', (e) => {
      if (mode === 'empty') e.result.mcpServers = [];
    });
  } else if (sub4 === 'agent mcp asset list') {
    replay('mcp-asset-list', (e) => {
      if (mode === 'inactive') e.result.assets.forEach((a) => (a.active = false));
      if (mode === 'empty') e.result.assets = [];
    });
  } else if (sub === 'agent test list') {
    replay('test-list', (e) => {
      if (mode === 'empty') e.result = [];
    });
  } else if (sub === 'agent test run') {
    if (!args.includes('--wait')) {
      replay('test-run-studio-pass', (e) => {
        e.result = { status: 'NEW', runId: '4KB000000000001' };
      });
    } else if (mode === 'in-progress') {
      replay('test-run-studio-pass', (e) => {
        e.result = { status: 'IN_PROGRESS', runId: '4KB000000000002' };
      });
    } else if (mode === 'legacy-fail') {
      replay('test-run-legacy-fail');
    } else if (mode === 'fail') {
      replay('test-run-studio-fail');
    } else {
      replay('test-run-studio-pass');
    }
  } else if (sub4 === 'agent mcp asset afscript') {
    if (mode === 'fail') {
      const envelope = {
        status: 1,
        name: 'ToolNotFound',
        message: 'Tool not found on MCP server.',
        exitCode: 1,
        warnings: [],
      };
      process.stdout.write(JSON.stringify(envelope, null, 2) + '\n');
      process.exitCode = 1;
      return;
    }
    const bundleName = flagValue('--authoring-bundle');
    const subagent = flagValue('--subagent') || 'escalation';
    const rel = bundleName
      ? path.join('force-app', 'main', 'default', 'aiAuthoringBundles', bundleName, bundleName + '.agent')
      : null;
    if (rel && fs.existsSync(rel)) {
      fs.appendFileSync(rel, '\n# injected by sf agent mcp asset afscript (' + subagent + ')\n', 'utf8');
    }
    replay('mcp-afscript-pass', (e) => {
      if (bundleName) {
        e.result.bundle.name = bundleName;
        e.result.bundle.file = rel;
        e.result.bundle.subagents[0].name = subagent;
      }
      if (mode === 'mcp-multi') {
        e.result.actions.push({
          name: 'cancel_order',
          actionBlock: 'cancel_order:\n    description: "Cancel order"',
          reasoningReference: 'cancel_order: @actions.cancel_order',
        });
        e.result.bundle.subagents[0].skipped = ['cancel_order'];
      }
    });
  } else if (sub === 'agent preview start') {
    replay('preview-start');
  } else if (sub === 'agent preview send' && mode === 'expired') {
    replay('preview-session-invalid');
  } else if (sub === 'agent preview send') {
    const sent = entries.filter((l) => JSON.parse(l).args[2] === 'send').length;
    replay('preview-send-' + ((sent % 3) + 1));
  } else if (sub === 'agent preview end') {
    replay('preview-end');
  } else {
    process.stderr.write('fake_sf: unhandled ' + args.join(' ') + '\n');
    process.exitCode = 2;
  }
}

if (args[0] === 'version') replay('version', (v) => (v.rootPath = process.env.FAKE_SF_ROOT));
else setTimeout(main, Number(process.env.FAKE_SF_DELAY || 0));
