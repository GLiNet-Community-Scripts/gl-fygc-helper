// SPDX-License-Identifier: GPL-3.0-or-later
// Use the signed-in GL admin panel’s native RPC client.
(() => {
  'use strict';
  const id = 'fygc-helper';
  if (document.getElementById(id)) return;
  const applications = document.currentScript?.dataset.layout === 'applications';

  const host = document.createElement('div');
  host.id = id;
  const root = host.attachShadow({mode: 'open'});
  const style = document.createElement('style');
  style.textContent = `
    :host { color-scheme:light; }
    * { box-sizing:border-box }
    dialog { --ink:#112f42; --muted:#516979; --edge:#dce6eb; --surface:white;
      --soft:#f2f7f9; --accent:#006c67; --tint:#def6ee; --red:#ae2c37;
      font:14px/1.5 system-ui,sans-serif; color:var(--ink); background:var(--surface);
      padding:0; width:min(510px,calc(100vw - 24px)); max-height:calc(100dvh - 24px);
      border:1px solid var(--edge); border-radius:16px; box-shadow:0 20px 65px #00273a36;
      overscroll-behavior:contain; text-align:left; }
    dialog::backdrop { background:#001b2b66 }
    dialog.quick { position:fixed; inset:auto; margin:0; width:min(340px,calc(100vw - 24px)) }
    .quick::backdrop { background:#001b2b18 }
    header,footer,.row { display:flex; align-items:center; gap:12px }
    header { border-bottom:1px solid var(--edge); padding:14px 22px }
    header strong { font-size:15px; flex:1 }
    main { padding:22px }
    footer { padding:15px 22px; gap:8px; justify-content:flex-end; flex-wrap:wrap;
      background:var(--soft); border-top:1px solid var(--edge) }
    h2 { font-size:21px; font-weight:650; letter-spacing:-.4px; line-height:1.3; margin:0 }
    p { color:var(--muted); margin:8px 0 0 }
    small { font-size:12px; color:var(--muted) }
    .badge { font-size:11px; text-transform:uppercase; font-weight:700; letter-spacing:1px;
      border:1px solid var(--edge); padding:3px 8px; border-radius:6px; color:var(--muted) }
    .glyph { display:grid; place-items:center; width:46px; height:46px; flex:none;
      background:var(--tint); color:var(--accent); border-radius:14px }
    button { cursor:pointer; border:1px solid var(--edge); border-radius:8px;
      padding:10px 14px; font:600 13px/1.4 system-ui,sans-serif;
      color:var(--ink); background:var(--surface); min-height:40px }
    button:hover { filter:brightness(.94); text-decoration:underline }
    button:focus-visible { outline:3px solid #268fda; outline-offset:2px }
    .close { font:24px/1 system-ui,sans-serif; padding:0; width:36px; min-height:36px;
      background:transparent; border:0; color:var(--muted) }
    .primary { background:#007871; color:white; border-color:transparent }
    .danger { background:#b42535; color:white; border-color:transparent }
    .delete { margin-right:auto; color:var(--ink); background:none; border-color:transparent }
    summary,a { color:var(--accent); cursor:pointer; font-weight:600 }
    ul { list-style:none; padding:0; margin:18px 0 0; border-block:1px solid var(--edge) }
    li { display:flex; align-items:center; justify-content:space-between; gap:8px;
      font-size:13px; padding:10px 0 }
    li+li { border-top:1px solid var(--edge) }
    li span { color:var(--accent); font-weight:600; font-size:12px }
    .note { font-size:12px; margin-top:16px }
    .note button { flex:none; padding:6px 10px; min-height:36px }
    .settings { flex-wrap:wrap; gap:8px; margin-top:8px }
    .settings + small { display:block; margin-top:10px }
    .settings select { flex:1; min-width:0; padding:8px; border-radius:8px; font:inherit;
      background:var(--surface); color:var(--ink); border:1px solid var(--edge) }
    .settings button:disabled { opacity:.55; cursor:default }
    .warning { border-left:3px solid #e5a116; padding-left:10px; color:var(--ink) }
    .evidence { margin-top:12px; overflow-wrap:anywhere }
    .evidence code { display:block; font-size:13px; font-weight:600 }
    .evidence textarea { display:block; width:32.5ch; max-width:100%; margin:6px 0;
      padding:0; border:0; font:12px/1.5 monospace; color:inherit; background:transparent;
      resize:none; overflow-wrap:anywhere; word-break:break-all }
    .evidence button { padding:5px 10px; min-height:34px; font-size:12px }
    .evidence small { display:block; margin-top:4px }
    .diagnostic { border-top:1px solid var(--edge); padding-top:12px; overflow-wrap:anywhere }
    .diagnostic details { margin:10px 0 }
    .diagnostic textarea { display:block; margin:10px 0; width:100%; font:12px/1.5 monospace;
      border:1px solid var(--edge); background:var(--soft); color:var(--ink); padding:8px }
    .diagnostic button, main > button { margin:10px 8px 0 0 }
    main { overflow-wrap:anywhere }
    .credit { font-size:11px }
    .credit a { color:inherit; font-weight:500; text-decoration:none }
    .credit a:hover, .credit a:focus-visible { text-decoration:underline }
    @media(max-width:460px) {
      header,footer,main { padding:15px }
      footer button { width:100% }

      h2 { font-size:18px }
    }
    dialog.dark { color-scheme:dark; --ink:#eef7f9; --muted:#b5c9d2; --edge:#385160; --surface:#122c3a;
      --soft:#0c2431; --accent:#82e6d3; --tint:#174945; --red:#ff9eaa }`;
  const panel = document.createElement('dialog');
  panel.setAttribute('aria-labelledby', 'title');
  root.append(style, panel);
  document.body.append(host);

  // GL swaps theme stylesheets independently of the browser's color preference.
  const systemDark = matchMedia('(prefers-color-scheme: dark)');
  function syncTheme() {
    const themes = [...document.head.querySelectorAll('link[rel~="stylesheet"]:not([disabled])')]
      .filter(link => ['theme-dark','theme-classic','theme-default'].includes(link.id) &&
        !link.disabled && !link.sheet?.disabled && (!link.media || matchMedia(link.media).matches));
    const current = themes[themes.length-1];
    panel.classList.toggle('dark',current ? current.id === 'theme-dark' : systemDark.matches);
  }
  const themeObserver = new MutationObserver(syncTheme);
  themeObserver.observe(document.head,{childList:true,subtree:true,attributes:true,
    attributeFilter:['id','disabled','rel','href','media']});
  document.head.addEventListener('load',syncTheme,true);
  systemDark.addEventListener('change',syncTheme);
  syncTheme();

  function element(tag, text, cls) {
    const e = document.createElement(tag);
    if (text) e.textContent = text;
    if (cls) e.className = cls;
    return e;
  }

  function icon(removed) {
    const ns = 'http://www.w3.org/2000/svg';
    const svg = document.createElementNS(ns, 'svg');
    svg.setAttribute('viewBox','0 0 24 24');
    svg.setAttribute('width','23');
    svg.setAttribute('height','23');
    svg.setAttribute('aria-hidden','true');
    const path = document.createElementNS(ns,'path');
    path.setAttribute('d', removed
      ? 'M3 3l18 18M9 5a7 7 0 0 1 10 6 4 4 0 0 1 2 6M6 7a7 7 0 0 0-1 4 4 4 0 0 0 1 8h10'
      : 'M6 19a4 4 0 0 1-1-8 7 7 0 0 1 14 0 4 4 0 0 1-1 8Z');
    for (const [key,value] of Object.entries({fill:'none',stroke:'currentColor',
        'stroke-width':'1.8','stroke-linecap':'round','stroke-linejoin':'round'})) {
      path.setAttribute(key,value);
    }
    svg.append(path);
    return svg;
  }

  function button(label, action, cls) {
    const b = element('button', label, cls);
    b.type = 'button';
    b.addEventListener('click', action);
    return b;
  }

  const readme = 'https://github.com/RemoteToHome-io/gl-fygc-helper#readme';
  const labels = {
    removed:'GoodCloud removed', stock:'GoodCloud installed', partial:'GoodCloud state needs review', recover:'Applying recovery…',
    none:'No supported packages', loading:'Checking GoodCloud…', error:'Check FYGC status',
    busy:'FYGC is busy',
    uncertain:'Waiting for confirmation', writing:'Change in progress',
    prepare:'Preparing permissions…', remove:'Removing GoodCloud…', restore:'Restoring GoodCloud…',
    delete:'Deleting FYGC Helper…', update:'Updating FYGC…', updated:'FYGC updated',
    preferences:'Saving update settings…'
  };
  let state = 'loading';
  let components = [];
  let evidence = [], retained = [];
  let running = false, boot = false, shutdown = false, archiveRequired = false, archived = false;
  const archiveNotice = 'FYGC could not clear an old recovery archive. It may contain credentials. Select Report an issue on GitHub without sharing the archive.';
  function readEvidence(files) {
    if (files === undefined) return [];
    if (!files || typeof files !== 'object' || Array.isArray(files)) return null;
    const results = [];
    for (const [key,hash] of Object.entries(files)) {
      if (!['binary','script'].includes(key) || typeof hash !== 'string' ||
          !(hash === 'unavailable' || /^[0-9a-f]{64}$/.test(hash))) return null;
      results.push({path:key === 'binary' ? '/usr/bin/mptun' : '/etc/init.d/mptun',hash});
    }
    return results.length ? results : null;
  }
  function checksumControl(path,hash) {
    const entry = element('div','','evidence');
    entry.append(element('code',path));
    if (hash === 'unavailable') {
      entry.append(element('small','SHA-256 unavailable'));
      return entry;
    }
    const field = element('textarea');
    field.readOnly = true;
    field.value = hash;
    field.rows = 2;
    field.spellcheck = false;
    field.setAttribute('aria-label','SHA-256 for ' + path);
    const copy = button('Copy SHA-256',async () => {
      // Router dashboards often use HTTP, where the Clipboard API is unavailable.
      field.focus();
      field.select();
      let copied = false;
      try { copied = document.execCommand('copy'); } catch {}
      if (!copied && navigator.clipboard?.writeText) {
        try { await navigator.clipboard.writeText(hash); copied = true; } catch {}
      }
      copy.textContent = copied ? 'Copied' : 'Copy manually';
    });
    copy.setAttribute('aria-live','polite');
    entry.append(field,copy);
    return entry;
  }
  function showEvidence(body) {
    if (evidence.some(file => file.modified)) {
      const warning = element('div','','warning');
      warning.append(element('strong','Changed cloud software'),
        element('p','A previous upgrade or local change can explain a different checksum. Malware is also possible. Save the paths and SHA-256 values below for investigation.'));
      for (const file of evidence) warning.append(checksumControl(file.path,file.hash));
      body.append(warning);
      return;
    }
    const plural = evidence.length > 1;
    const subject = plural ? 'these files' : 'this file';
    const warning = element('div','','warning');
    warning.append(element('strong',plural ? 'Unrecognized executables' : 'Unrecognized executable'));
    if (running) warning.append(element('p','The unrecognized program /usr/bin/mptun is running.'));
    if (boot) warning.append(element('p','The router has an mptun startup link. Ask the FYGC maintainers on GitHub before rebooting if you do not recognize it.'));
    if (shutdown) warning.append(element('p','The router has an mptun shutdown link. Ask the FYGC maintainers on GitHub before shutting down if you do not recognize it.'));
    const reason = 'The cloud package lists on this router don’t include ' + subject + '. ';
    const action = state === 'stock' ? 'FYGC will leave ' + subject + ' in place.'
      : otherComponentsRemoved ? 'FYGC left ' + subject + ' in place. All other cloud components were removed as intended.'
      : running || boot || shutdown ? 'Review the activity shown above before taking action.'
      : 'Other cloud components may still be present. FYGC couldn’t verify that removal finished.';
    warning.append(element('p',reason + action),
      element('p','A firmware upgrade may have left ' + subject + ' behind. Another program, including malware, could also have added or changed ' +
        (plural ? 'them.' : 'it.') + ' Do not run or manually delete unknown files. Include the paths and available checksums if you report this on GitHub.'));
    for (const {path,hash} of evidence) warning.append(checksumControl(path,hash));
    body.append(warning);
  }
  let otherComponentsRemoved = false;
  let preparation = false;
  let firmwareDefaults = false;
  let blockedInterface = '';
  let checkpointFiles = '', checkpointPending = false, startupDefaults = false, pendingLinks = false, firmwareLinks = false, recordedEngine = '', recoveryReview = false;
  let brokenRegistration = false;
  let restricted = false;
  const restrictedUpdates = data => data.checkpoint_pending === true || data.recovery_review === true || data.registration === 'broken' ||
    data.registration_required === true;
  let packaged = false;
  let repositoryEligible = false;
  let updatable = false;
  let recoveryNotice = '';
  function offlineNotice(data) {
    if (data.packaged !== true) return '';
    const notes = [];
    if (data.registration === 'broken') {
      notes.push('The package manager reports a broken FYGC installation. Select Report an issue on GitHub before updating or deleting FYGC.');
    }
    if (data.registration === 'absent') notes.push('FYGC is missing from the package manager. If you just rebooted, wait a few minutes and reopen FYGC Helper. If still missing, select Report an issue on GitHub before reinstalling.');
    if (data.registration_required === true) {
      notes.push(data.cache === 'ready'
        ? 'The offline installer is ready. Select Report an issue on GitHub for help restoring APK registration before updating.'
        : 'Select Report an issue on GitHub for help restoring APK registration before updating FYGC. A matching installer cache is required.');
    } else if (['missing','stale','invalid'].includes(data.cache)) {
      const advice = data.cache !== 'invalid' && data.updatable === true && !restrictedUpdates(data)
        ? 'Select Update FYGC before upgrading firmware to refresh the cache, even if FYGC is current.'
        : 'Wait to upgrade firmware. Select Report an issue on GitHub for help with the offline installer.';
      notes.push('The offline installer cache is ' + data.cache + '. ' + advice);
    }
    return notes.join(' ');
  }
  let updates = {};
  const modes = {manual:'Manual only',notify:'Check daily and notify',automatic:'Check and install daily'};
  const version = v => typeof v === 'string' && /^(?:0|[1-9]\d{0,5})(?:\.(?:0|[1-9]\d{0,5})){2}$/.test(v);
  const timestamp = t => typeof t === 'string' && /^[1-9]\d{9}$/.test(t);
  function updateInfo(data) {
    if (data.warning === 'repair') return {warning:'repair',id:data.notice_id === 'repair' ? 'repair' : null};
    if (!Object.keys(modes).includes(data.mode)) return {};
    if (!updatable) {
      if (restricted && packaged && data.updatable === undefined && version(data.installed)) {
        return {mode:data.mode,installed:data.installed};
      }
      return {};
    }
    const info = {mode:data.mode};
    if (version(data.installed)) info.installed = data.installed;
    if (version(data.available) && info.installed) {
      const parts = info.installed.split('.');
      const difference = data.available.split('.').map((n,i) => n - parts[i]).find(n => n);
      if (difference > 0) info.available = data.available;
    }
    if (timestamp(data.last_check)) {
      const last = Number(data.last_check)*1000;
      info.checked = new Date(last).toLocaleString();
      info.overdue = Date.now() - last > 48*60*60*1000;
    }
    if (data.mode !== 'manual' && data.warning === 'firmware' && timestamp(data.notice_id)) {
      info.warning = 'firmware';
      info.id = data.notice_id;
    }
    return info;
  }
  const reviewMessage = 'GoodCloud remains removed. FYGC could not verify the recovery record. Leave FYGC installed and select Report an issue on GitHub. Include the error code, router model and firmware version.';
  const reloadNotice = 'Change verified. Reload the admin page to refresh the vendor menus.';
  function componentNames(flags) {
    const names = [];
    if (flags?.account === true) names.push('GL.iNet Account');
    if (flags?.cloud === true) {
      names.push(flags.terminal === true ? 'GoodCloud & remote terminal' : 'GoodCloud');
    } else if (flags?.terminal === true) names.push('Remote terminal');
    if (flags?.s2s === true) names.push('Site-to-Site');
    if (flags?.goodpas === true) names.push('GoodPAS (AstroWarp)');
    return names;
  }
  // Browser storage holds only a check hint and notice acknowledgments. Always read fresh state.
  const flag = 'fygc.checkRequired';
  const uncertain = 'A change may still be running. Wait for it to finish, then select Check status. This will not repeat the change.';
  const deletionUnknown = 'The router did not confirm deletion. Wait a few minutes, then reload the admin page. If FYGC is still visible, select Check status. If it disappears, check System → Software → Installed in LuCI. If you cannot check, report the issue before reinstalling.';
  function pendingNotice() {
    return needsCheck === 'update' ? updateUnknown : needsCheck === 'delete' ? deletionUnknown : uncertain;
  }
  const repair = 'FYGC needs repair. Do not use Update FYGC or Delete plugin. Select Check status. ' +
    'If the warning remains, select Report an issue on GitHub before reinstalling. Wait to upgrade firmware.';
  const updateUnknown = 'The update may still be running. Wait a few minutes, select Check status, then reload the admin page. ' +
    'Compare the installed version with the latest stable FYGC release on GitHub. Check that GoodCloud is in the same state and no warnings appear. If anything is unclear, report it on GitHub before updating, deleting or reinstalling FYGC or upgrading firmware.';
  const busyMessage = 'Another operation is in progress. If you just installed or upgraded FYGC, it may be saving recovery files. Give it up to two minutes, then select Check status. If a firmware upgrade is running, wait until it finishes.';
  const updateStops = {
    busy:busyMessage,
    refused:'FYGC stopped before installing the update. Select Check status and resolve any warning before updating again.',
    recovery_review:'FYGC stopped before installation because it could not verify recovery data. ' + reviewMessage,
    update_preflight:'No update was installed. Check Internet in the admin panel. Include any download or storage warning if you report the issue. ' +
      'Wait for other package operations to finish. Select Check status before retrying. Never bypass verification.',
    update_repair:'FYGC stopped before installation because the existing package files need attention. ' + repair
  };
  const removalChecks = 'If your hardware switch is assigned to GoodPAS, reassign it before removal.';
  const messages = {
    busy:busyMessage,
    invalid_preferences:'FYGC cannot verify its update settings. Select Check status. Dashboard changes are blocked. If this returns, select Report an issue on GitHub.',
    confirmation_required:'FYGC found a GoodCloud account link. The dashboard cannot remove GoodCloud while this link remains. ' +
      'Connect by Wi-Fi or Ethernet. If you own the account and no longer need remote access, you can unlink the router in GoodCloud. This may clear the link on the router. If the warning remains or you need remote access, select Report an issue on GitHub.',
    preparation_required:'Select Check status, then Prepare permissions if offered. Review the change before confirming. Removal is a separate step.',
    checkpoint:'FYGC found an unfinished recovery file before it could restore GoodCloud. Select Check status to see the current state.',
    recovery_review:reviewMessage,
    refused:'A safety check stopped this action. Some steps may have finished. Select Check status before trying again.',
    preflight_unavailable:'FYGC could not check the services. No changes were made. Wait for the router to finish starting up, then select Check status.',
    forbidden:'Sign in to the router as administrator, then reopen FYGC Helper.',
    verify_failed:'FYGC could not confirm the result. Select Check status before repeating the action. If the result is unclear, use the help section below.',
    runtime_unknown:'Service status could not be verified. Wait a moment, then select Check status. Do not repeat the change until you know the result.',
    wrong_state:'The router state changed since you confirmed. Select Check status and review the choices again.',
    archive_changed:'Restore now requires a private archive. No files were restored. Select Check status, then Restore GoodCloud if offered. Review the new confirmation.',
    schedule_conflict:'FYGC could not verify the AstroWarp scan schedule (aw_arp_scan). Do not change scheduled tasks. ' +
      'Select Check status. If you recently updated FYGC, see Troubleshooting before rebooting. If this returns, report it on GitHub.',
    scan_isolated:'FYGC disabled the AstroWarp scan and saved a private copy. Removal may be unfinished. Select Check status to see your options. Restoring GoodCloud leaves the scan disabled.',
    scan_review:'FYGC found an unrecognized AstroWarp scan (aw_arp_scan). A previous attempt may have disabled it. ' +
      'Select Disable task and continue to review the backup and removal plan, or Cancel to leave things as they are.',
    missing_record:'FYGC found its recovery folder but the file that records the last change is missing. Leave FYGC installed. Select Check status. If this returns, select Report an issue on GitHub.',
    failed:'The helper reported an error. Select Check status. If this repeats, select Report an issue on GitHub and describe what you selected.',
    unavailable:'FYGC did not receive a complete response. Check your local connection, wait a moment and select Check status.',
    invalid_args:'Reload the admin page and reopen FYGC Helper. If the router still rejects the request, select Report an issue on GitHub.',
    unsupported:'This helper does not support that action. Reload the admin page and reopen FYGC Helper. If the option still fails, select Report an issue on GitHub and include your FYGC version.'
  };
  // Public identifiers are stable even when the wording changes.
  const problems = {
    partial:['101','GoodCloud state needs review'],
    removing:['102','GoodCloud removal did not finish'],
    restoring:['103','GoodCloud restoration did not finish'],
    review:['104','Files for review'],
    running:['105','Unrecognized program running'],
    boot:['106','Unrecognized startup or shutdown link'],
    schedule_conflict:['107','AstroWarp schedule needs review'],
    scan_review:['108','AstroWarp scheduled task detected'],
    archive_changed:['109','Restore needs your confirmation'],
    recovery_review:['110','Recovery files need review'],
    refused:['111','FYGC stopped the requested change'],
    confirmation_required:['112','GoodCloud account link needs review'],
    preparation_required:['113','Prepare permissions first'],
    wrong_state:['114','Router state changed'],
    verify_failed:['115','FYGC could not confirm the result'],
    none:['116','No supported cloud packages found'],
    unknown:['117','Unrecognized executable found'],
    archived:['118','Private recovery files retained'],
    scan_isolated:['119','Scan disabled, removal unconfirmed'],
    permissions:['120','Recovery permissions changed'],
    checkpoint:['121','Recovery file pending'],
    missing_record:['122','Recovery record missing'],
    busy:['201','FYGC is busy'],
    forbidden:['202','Sign in as administrator'],
    unavailable:['203','No complete response from the router'],
    uncertain:['204','Waiting for confirmation'],
    runtime_unknown:['205','Service status could not be verified'],
    preflight_unavailable:['206','Could not check services before making changes'],
    failed:['207','FYGC could not complete the request'],
    invalid_args:['208','Dashboard request rejected'],
    unsupported:['209','Action unavailable on this version'],
    invalid_preferences:['301','Update settings need review'],
    update_preflight:['302','Update checks did not pass'],
    update_uncertain:['303','Update result unknown'],
    update_repair:['304','FYGC installation needs repair'],
    cache:['305','Offline recovery files need attention'],
    registration:['306','Package registration needs attention'],
    update_refused:['307','Update stopped before installation']
  };
  const recoveryActions = {
    'repair-permissions':['Repair permissions and reapply','Connect locally over Wi-Fi or Ethernet and make sure you have a backup. FYGC will remove group write access from /etc if needed (0775 to 0755), make its recovery folders private and check GoodCloud removal again. If repair completes, any unfinished choice to restore firmware startup links will be cancelled. If APK registration is missing and the offline installer is ready, FYGC will try to register the same version from that installer. This can disconnect cloud management. Restoring GoodCloud later leaves /etc at 0755.'],
    'resume-removal':['Resume removal','Continue removing cloud components using the saved recovery record. This can disconnect cloud management. Use a local connection.'],
    'rollback-removal':['Restore GoodCloud','Put the saved cloud files back and stop automatic removal. Any scan disabled separately stays disabled. Review remote access settings afterward.'],
    'retry-restore':['Retry restoration','Continue restoring the original cloud files. Review remote access settings afterward.'],
    'stop-review':['Stop program','Stop the running mptun service. This may interrupt a tunnel. The file stays in place and the program may start again.'],
    'disable-review':['Stop and disable startup','Stop the running mptun service and back up its startup link before disabling that link. This may interrupt a tunnel. The executable stays in place.'],
    'finish-disable':['Finish disabling startup','The program has stopped. Remove the startup link that matches the saved backup. The executable stays on the router.'],
    'isolate-scan':['Disable task and continue','Back up the unrecognized aw_arp_scan task privately, disable it and continue GoodCloud removal. Restoring GoodCloud will not re-enable this task. Use a local connection.']
  };
  const isDigest = value => typeof value === 'string' && /^[a-f0-9]{64}$/.test(value);
  let scanNotice = '', retainedScan = false, meshActive = false;
  let choices = {}, problem = '', device = {}, expandedIssue;
  const project = 'https://github.com/RemoteToHome-io/gl-fygc-helper';
  const reportLink = () => externalLink('Report an issue on GitHub ↗',project + '/issues/new?template=fygc-help.yml');
  function diagnostics(issue) {
    const [number,heading] = problems[issue];
    const code = 'FYGC-' + number;
    const section = element('div','','diagnostic note');
    section.append(element('p','For more details and next steps, select Troubleshooting below.'));
    section.append(externalLink(code + ' · Troubleshooting', project + '/blob/main/docs/troubleshooting.md#fygc-' + number));
    const details = element('details');
    details.append(element('summary','Need help with FYGC?'),
      element('p','Review the details below, select Copy diagnostic details and paste them into Dashboard details on the GitHub form. Reports are public. Remove sensitive information before submitting. Nothing is sent automatically.'));
    const lines = [code + ' · ' + heading];
    if (typeof device.model === 'string' && /^GL-[A-Z]+[0-9]+[A-Z]*$/.test(device.model) && device.model.length <= 20)
      lines.push('Model ' + device.model);
    if (typeof device.firmware === 'string' && /^\d+\.\d+\.\d+(?:-op\d+)?$/.test(device.firmware) && device.firmware.length <= 24)
      lines.push('Firmware ' + device.firmware);
    if (issue !== 'update_uncertain' && typeof device.helper === 'string' && version(device.helper)) lines.push('FYGC ' + device.helper);
    if (recordedEngine) lines.push('Recorded FYGC ' + recordedEngine);
    for (const file of evidence) lines.push(file.path + ' SHA-256 ' + file.hash);
    if (issue === 'scan_review' && isDigest(choices['isolate-scan']))
      lines.push('/etc/gl_crontabs/crontabs.d/aw_arp_scan SHA-256 ' + choices['isolate-scan']);
    if (running) lines.push('mptun running');
    if (boot) lines.push('mptun startup link');
    if (shutdown) lines.push('mptun shutdown link');
    const field = element('textarea');
    field.readOnly = true;
    field.setAttribute('aria-label','FYGC diagnostic details');
    field.value = lines.join('\n');
    field.rows = Math.min(lines.length + 1,7);
    const copy = button('Copy diagnostic details',async () => {
      field.focus(); field.select();
      let copied = false;
      try { copied = document.execCommand('copy'); } catch {}
      if (!copied && navigator.clipboard?.writeText) {
        try { await navigator.clipboard.writeText(field.value); copied = true; } catch {}
      }
      copy.textContent = copied ? 'Copied' : 'Copy manually';
    });
    copy.setAttribute('aria-live','polite');
    details.dataset.issue = issue;
    details.open = expandedIssue === issue;
    details.append(field,copy,element('p','Optional walkthrough. Leave passwords and personal information out of your chat.'),
      externalLink('Get a step-by-step prompt for ChatGPT or Claude ↗',
        project + '/blob/main/docs/troubleshooting.md#step-by-step-help-with-chatgpt-or-claude'));
    section.append(details,reportLink());
    return section;
  }
  function recoveryButtons(body) {
    for (const key of Object.keys(choices)) {
      const [label] = recoveryActions[key];
      const start = button(label,() => {
        if (panel.open && panel.contains(start) && !pending && !needsCheck && choices[key]) show(key);
      });
      body.append(start);
    }
  }

  function problemFor(data) {
    if (data.warning === 'repair') return 'update_repair';
    if (data.schedule_conflict === true) return 'schedule_conflict';
    if (running) return 'running';
    if (boot || shutdown) return 'boot';
    if (state === 'partial') {
      if (data.permissions === true) return 'permissions';
      if (data.interrupted === 'removing' || data.interrupted === 'restoring') return data.interrupted;
      if (checkpointPending && !evidence.length) return 'checkpoint';
      return otherComponentsRemoved ? 'review' : 'partial';
    }
    if (state === 'none') return 'none';
    if (recoveryReview) return 'recovery_review';
    if (checkpointPending) return 'checkpoint';
    if (evidence.length) return 'unknown';
    if (brokenRegistration || data.registration_required || data.registration === 'absent') return 'registration';
    if (recoveryNotice) return 'cache';
    return archived ? 'archived' : '';
  }
  function readChoices(data) {
    if (data.warning === 'repair' || data.schedule_conflict || data.recovery_review ||
        !['stock','partial'].includes(state) || !data.actions) return;
    for (const [key,token] of Object.entries(data.actions)) {
      if (!isDigest(token)) continue;
      if (problem === 'permissions') {
        if (key === 'repair-permissions') choices[key] = token;
        continue;
      }
      if ((key === 'finish-disable' && boot && !shutdown && !running && evidence.length) ||
          (running && evidence.some(f => f.path === '/usr/bin/mptun') &&
           (key === 'stop-review' || (key === 'disable-review' && boot))) ||
          (state === 'partial' && !otherComponentsRemoved &&
            ((data.interrupted === 'removing' && ['resume-removal','rollback-removal'].includes(key)) ||
             (data.interrupted === 'restoring' && key === 'retry-restore'))))
        choices[key] = token;
    }
  }
  let generation = 0;
  let pending = false;
  let writing = false;
  let needsCheck = '';
  let notice = '';
  let dashboard;
  try {
    const hint = sessionStorage.getItem(flag);
    if (hint === '1' || hint === 'delete' || hint === 'update' || Object.prototype.hasOwnProperty.call(updateStops,hint)) {
      needsCheck = hint;
    }
  } catch {}
  // The stock header reads cloud.get_config during creation, even when hidden.
  // Share only the in-flight status read with the dashboard. Never cache a
  // removal decision across page changes, restores or sign-ins.
  let loginRead;
  let loginEpoch = 0;
  let detachHeader = () => {};
  function readStatus(client) {
    if (loginRead) return loginRead;
    const read = loginRead = Promise.resolve(client.call(window,'call',['sid','fygc','status',{}],
      {isCancel:false,timeout:120000}));
    const clear = () => { if (loginRead === read) loginRead = undefined; };
    read.then(clear,clear);
    return read;
  }
  function installHeaderGuard() {
    if (applications || document.currentScript?.dataset.header !== 'cloud' ||
        '$rpcRequest' in window) return;
    // GL assigns the client once, then the home bundle captures it by value.
    // Replace this one-shot setter with an ordinary writable property immediately.
    Object.defineProperty(window,'$rpcRequest',{configurable:true,set(native) {
      let active = true;
      function guarded(...args) {
        const [op,p,options] = args;
        if (!active || writing || needsCheck || op !== 'call' || !Array.isArray(p) ||
            p.length !== 4 || p[0] !== 'sid' || p[1] !== 'cloud' || p[2] !== 'get_config' ||
            !p[3] || Object.getPrototypeOf(p[3]) !== Object.prototype || Object.keys(p[3]).length ||
            options?.isCancel !== false || Object.keys(options).length !== 1)
          return native.apply(this,args);
        const forward = () => native.apply(this,args);
        const epoch = loginEpoch;
        const current = () => active && epoch === loginEpoch && !writing && !needsCheck;
        // A stock header must never wait for a helper scan. Only a missing
        // factory handler warrants waiting for a verified removal status.
        async function checkHeader() {
          const probe = await native.call(window,'call',['sid','fygc','header',{}],
            {isCancel:false,timeout:5000});
          if (!current() || probe?.ok !== true || probe.missing !== true) return;
          return readStatus(native);
        }
        return checkHeader().then(info => {
          if (current() && info?.ok === true && info.cloud_missing === true &&
              (info.state === 'removed' || (info.state === 'partial' && info.review_only === true)))
            return {cloud_enable:false};
          return forward();
        },forward);
      }
      Object.defineProperty(window,'$rpcRequest',{configurable:true,enumerable:true,writable:true,
        value:typeof native === 'function' ? guarded : native});
      detachHeader = () => {
        active = false;
        if (window.$rpcRequest === guarded) window.$rpcRequest = native;
      };
    }});
  }
  installHeaderGuard();
  function markCheck(value) {
    needsCheck = value;
    try {
      if (value) sessionStorage.setItem(flag,value);
      else sessionStorage.removeItem(flag);
    } catch {}
  }
  function open(view) {
    show(view);
    if (!pending && !needsCheck) request('status');
  }
  async function request(method, choice) {
    const reading = method === 'status';
    const recovering = method === 'recover';
    if (recovering && !isDigest(choices[choice])) return;
    const deleting = method === 'delete';
    const updating = method === 'update';
    const original = state;
    const saving = method === 'preferences';
    const optingOut = saving && restricted && choice === 'manual' &&
      ['notify','automatic'].includes(updates.mode);
    const installed = updates.installed;
    if (saving && !optingOut && (!updatable || !updates.mode || !Object.keys(modes).includes(choice) || (choice === updates.mode && !updates.overdue))) return;
    const confirm = recovering ? (choice === 'isolate-scan' ? 'isolate-defaults' : choice) + ':' + choices[choice] : deleting ? 'delete_' + state : saving ? choice :
      method === 'restore' && archiveRequired ? 'restore_archive' : method;
    if (pending || writing || !dashboard || state === 'updated' || (!reading && needsCheck)) return;
    const token = ++generation;
    choices = {}; problem = ''; scanNotice = ''; retainedScan = meshActive = false;
    retained = [];
    running = boot = shutdown = archived = archiveRequired = false;
    pending = true;
    notice = '';
    recoveryNotice = '';
    components = [];
    evidence = [];
    otherComponentsRemoved = false;
    preparation = false;
    checkpointFiles = '';
    firmwareDefaults = checkpointPending = startupDefaults = pendingLinks = firmwareLinks = false; recordedEngine = ''; recoveryReview = false;
    brokenRegistration = false;
    restricted = false;
    packaged = false;
    repositoryEligible = false;
    updatable = false;
    updates = {};
    statusFrom = reading ? original : '';
    // 4.5 exposes the same authenticated call under $request. Choose once, before dispatch.
    let client, data;
    try {
      client = window.$rpcRequest ?? (applications && window.$request);
    } catch {
      // A failed client lookup leaves the dashboard unavailable without dispatching.
    }
    if (typeof client === 'function') {
      if (!reading) {
        writing = true;
        markCheck(updating ? 'update' : deleting ? 'delete' : '1');
      }
      state = reading ? 'loading' : method;
      render();
      try {
        const args = reading ? {} : {confirm:method === 'remove' ? 'remove_defaults_v1' : confirm};
        // Update allows 180 seconds plus two 105-second snapshots and proxy overhead.
        data = await (reading ? readStatus(client) : client.call(window,'call',['sid','fygc',method,args],
          {isCancel:false,timeout:recovering && choice === 'repair-permissions' ? 560000 : updating || recovering ? 410000 : 350000}));
      } catch {
        // Transport errors leave the outcome unknown. Never resubmit a write.
      }
    }
    if (!reading) writing = false;
    if (deleting && data?.ok === true && data.state === 'deleted') {
      markCheck('');
      detachHeader();
      observer.disconnect();
      themeObserver.disconnect();
      document.head.removeEventListener('load',syncTheme,true);
      headerObserver?.disconnect();
      intersection?.disconnect();
      panel.removeEventListener('close',syncEntry);
      sizeObserver?.disconnect();
      systemDark.removeEventListener('change',syncTheme);
      document.removeEventListener('visibilitychange',onReturn);
      window.removeEventListener('resize',onResize);
      dashboard = null;
      panel.close();
      entry.remove();
      marker.remove();
      headerStyle.remove();
      host.remove();
      return;
    }
    const validUpdate = updating && data?.ok === true && data.state === original &&
      data.updatable === true && data.packaged === true && data.recovery_review === undefined && !restrictedUpdates(data) &&
      (data.preparation === undefined || (data.preparation === true && original === 'stock')) &&
      version(data.version);
    // A dashboard remount still runs this copy of the script. Only a page reload replaces it.
    if (validUpdate && data.update === 'installed') {
      pending = false;
      markCheck('');
      state = 'updated';
      device = {...data.device, helper:data.version};
      recoveryNotice = offlineNotice(data);
      if (recoveryNotice) {
        problem = data.registration === 'absent' ? 'registration' : 'cache';
        recoveryNotice = 'Reload the admin page, then reopen FYGC Helper to review the offline installer and package status.';
      }
      notice = 'FYGC ' + data.version + ' installed. Reload the admin page to use the new version.';
      render();
      return;
    }
    const code = data?.ok === false ? data.code : null;
    // This refusal precedes all restore writes, even if the page remounted.
    if (method === 'restore' && (code === 'archive_changed' || code === 'checkpoint')) {
      markCheck('');
      pending = false;
      archiveRequired = false;
      state = 'error';
      problem = code;
      notice = messages[code];
      render();
      return;
    }
    if (updating && typeof code === 'string' && Object.prototype.hasOwnProperty.call(updateStops,code)) {
      markCheck(code);
      pending = false;
      state = code === 'busy' ? 'busy' : 'error';
      problem = code === 'refused' ? 'update_refused' : code;
      notice = updateStops[code];
      render();
      return;
    }
    if (token !== generation) {
      if (!reading && dashboard) {
        pending = false;
        state = 'uncertain';
        problem = updating ? 'update_uncertain' : 'uncertain';
        notice = pendingNotice();
        render();
      }
      return;
    }
    pending = false;
    if (method === 'remove' && code === 'scan_review' && isDigest(data.scan)) {
      markCheck('');
      state = 'error'; problem = 'scan_review';
      choices = {'isolate-scan':data.scan};
      notice = messages.scan_review;
      render();
      return;
    }
    const files = readEvidence(data?.unrecognized);
    running = data?.running === true;
    boot = data?.boot === true;
    shutdown = data?.shutdown === true;
    retained = Object.entries(data?.retained || {}).filter(([hash,path]) =>
      isDigest(hash) && typeof path === 'string' && /^\/[\w./-]{1,255}$/.test(path));
    archived = data?.archived === true;
    archiveRequired = data?.archive_required === true;
    if (method === 'remove' && data?.ok === false && code === 'incomplete_removal' && files?.length) {
      otherComponentsRemoved = !running && !boot && !shutdown && data.review_only === true;
      markCheck('');
      state = 'partial';
      evidence = files;
      problem = problemFor(data);
    } else if (data?.ok === true && ['removed','stock','partial','none'].includes(data.state)
        && files && (!files.length || ['stock','partial'].includes(data.state))
        && (data.recovery_review === undefined ||
          (data.recovery_review === true && data.state === 'removed'))
        && (data.preparation === undefined ||
          (data.preparation === true && data.state === 'stock' && method !== 'prepare'))
        && (reading || (recovering ? data.recovered === choice : saving ? data.mode === choice && data.state === original &&
            data.packaged === true && (optingOut
              ? restrictedUpdates(data) && data.updatable === undefined && data.installed === installed
              : data.updatable === true && data.recovery_review === undefined && !restrictedUpdates(data))
          : updating ? validUpdate && data.update === 'current'
          : data.state === (method === 'remove' ? 'removed' : 'stock')))) {
      state = data.state;
      otherComponentsRemoved = !running && !boot && !shutdown && state === 'partial' && files.length > 0 && data.review_only === true;
      evidence = files;
      preparation = data.preparation === true;
      startupDefaults = data.state === 'removed' && data.startup_defaults === true;
      checkpointPending = data.checkpoint_pending === true;
      checkpointFiles = checkpointPending ? data.checkpoint_files : '';
      firmwareDefaults = data.firmware_defaults === true;
      blockedInterface = firmwareDefaults && data.interrupted === 'removing' &&
        (data.blocked_interface === 'wg1' || data.blocked_interface === 'mptun0') ? data.blocked_interface : '';
      pendingLinks = data.pending_links === true && data.firmware_links === true;
      firmwareLinks = data.interrupted === 'restoring' && data.firmware_links === true;
      recordedEngine = data.interrupted && version(data.recorded_engine) ? data.recorded_engine : '';
      recoveryReview = data.recovery_review === true;
      packaged = data.packaged === true;
      brokenRegistration = data.registration === 'broken';
      restricted = restrictedUpdates(data);
      updatable = packaged && !restricted && data.updatable === true;
      updates = updateInfo(data);
      recoveryNotice = offlineNotice(data);
      device = data.device || {};
      meshActive = data.mesh === true;
      retainedScan = data.scan_backup === 'retained';
      if (data.scan_backup === 'retired' || retainedScan) {
        scanNotice = 'FYGC found a private AstroWarp scan backup in /etc/gl-fygc-scan/. ' +
          (data.scan_backup === 'retired' ? 'The original task file is absent. Restoring GoodCloud will not re-enable this copy.'
            : 'The original task file remains. ' + (state === 'stock'
              ? 'Select Remove GoodCloud to review the task.'
              : 'Do not change scheduled tasks. Select Report an issue on GitHub for help.'));
      }
      problem = problemFor(data);
      repositoryEligible = packaged && data.registration === 'present' && !restricted &&
        ['', 'archived', 'cache'].includes(problem);
      readChoices(data);
      if (state === 'stock' || state === 'removed') components = componentNames(data.components);
      markCheck('');
      if (updates.warning === 'repair') {
        state = 'error';
        updatable = false;
        notice = repair;
      } else if (recovering) {
        notice = choice === 'stop-review' ? 'FYGC stopped the program. The file remains on the router.'
          : choice === 'finish-disable' ? 'FYGC disabled the startup link. The executable remains on the router.'
          : choice === 'disable-review' ? 'FYGC stopped the program and disabled its startup link. The executable remains on the router.'
          : choice === 'isolate-scan' ? 'FYGC disabled the scheduled task. FYGC saved a private copy. Do not share it. Reload the admin page to refresh the menus.'
          : reloadNotice;
      } else if (saving) notice = 'Update settings saved.';
      else if (updating) notice = 'FYGC ' + data.version + ' is up to date.' +
        (data.cache === 'ready' ? ' The offline installer cache is ready.' : '');
      else if (method === 'prepare') notice = 'Permissions prepared. GoodCloud is still installed.';
      else if (!reading) notice = reloadNotice;
    } else {
      if (recovering && choice === 'isolate-scan' && code === 'scan_isolated') markCheck('');
      state = code === 'busy' ? code : 'error';
      problem = typeof code === 'string' && Object.prototype.hasOwnProperty.call(messages,code) && code !== 'scan_review' ? code : 'unavailable';
      notice = typeof code === 'string' && code !== 'scan_review' && Object.prototype.hasOwnProperty.call(messages,code)
        ? messages[code] : messages.unavailable;
      // Exit 4 can follow a partial stop. Keep the status check required, but
      // distinguish a returned refusal from a missing reply to a previous write.
      if (!reading && code === 'refused') {
        const control = method === 'remove' ? data.control : null;
        if (control === 'hwswitch' || control === 'goodpas' || control === 's2s')
          notice = 'FYGC stopped before making any changes. Select Check status before trying again.';
        if (method === 'remove' && data.modified && typeof data.modified === 'object') {
          evidence = Object.entries(data.modified).filter(([path,hash]) =>
            /^\/[\w./-]{1,255}$/.test(path) && isDigest(hash)).map(([path,hash]) => ({path,hash,modified:true}));
          notice = 'FYGC stopped before removal because code on your router differs from the firmware. Leave these files in place and investigate before retrying.';
        } else if (method === 'restore' && data.control === 'restore_links') {
          notice = 'GoodCloud is still removed. FYGC could not verify which cloud services should start ' +
            'with this firmware, so it stopped before restoring any files. Leave FYGC installed. ' +
            'Select Report an issue on GitHub and include your router model and firmware version.';
        } else if (control === 'wg1' || control === 'mptun0') {
          notice = 'FYGC stopped before making any changes. The network interface ' + control +
            ' is present even though ' + (control === 'wg1' ? 'Site-to-Site' : 'GoodPAS (AstroWarp)') +
            ' appears idle. Another service may be using it. Do not delete or rename it. ' +
            'Wait a moment and select Check status. If this happens again, select Report an issue on GitHub.';
        } else if (control === 'inventory' || control === 'record') {
          notice = 'FYGC stopped before making any changes. ' + (control === 'inventory'
            ? 'FYGC could not verify the cloud files or startup links against this firmware. Leave the files in place.'
            : 'FYGC found an existing recovery folder. Do not delete it.') +
            ' Select Check status. If no recovery option appears, select Report an issue on GitHub.';
        } else if (control === 'hwswitch') notice += ' The hardware switch is assigned to GoodPAS. Reassign it only if you no longer need that shortcut.';
        else if (control === 'goodpas' || control === 's2s') {
          notice += ' ' + (control === 'goodpas' ? 'GoodPAS (AstroWarp)' : 'Site-to-Site') + ' is on. Turn it off only if you no longer need it.';
        } else notice += ' Follow any recovery prompt. If the cause is unclear, select Report an issue on GitHub.';
      } else if (reading && updateStops[needsCheck]) {
        problem = needsCheck === 'refused' ? 'update_refused' : needsCheck;
        notice += ' ' + updateStops[needsCheck];
      } else if (needsCheck && !['forbidden','invalid_args','confirmation_required',
          'unsupported','wrong_state','busy','preflight_unavailable','preparation_required','recovery_review','schedule_conflict','scan_isolated'].includes(code)) {
        state = 'uncertain';
        problem = needsCheck === 'update' ? 'update_uncertain' : 'uncertain';
        notice = needsCheck === '1' ? notice + ' ' + uncertain : pendingNotice();
      }
    }
    render();
    // One read after a lost reply. Never repeat the write or cross a dashboard remount.
    if (!reading && !updating && !deleting && data == null && state === 'uncertain' && panel.open) {
      setTimeout(() => {
        if (token === generation && panel.open && !document.hidden && needsCheck === '1' &&
            state === 'uncertain' && !pending && !writing) request('status');
      },5000);
    }
    if (reading && updates.id && !panel.open) showNotice();
  }
  function render() {
    refresh();
    if (panel.open) show(screen);
  }
  function externalLink(label, url) {
    const link = element('a',label);
    link.href = url;
    link.setAttribute('aria-label',label.replace(' ↗','') + ' (opens in a new tab)');
    link.target = '_blank';
    link.rel = 'noopener noreferrer';
    return link;
  }
  function documentation() {
    const details = element('details','','note');
    details.append(element('summary','What is FYGC Helper?'),
      element('p','Fix Your GoodCloud Helper (FYGC) is an independent add-on installed by a router administrator. It lets you remove or restore GL.iNet cloud management locally. It can repeat removal after a firmware upgrade that retains settings.'),
      element('p',(components.length ? 'This router’s cloud components include ' + components.join(', ') + '. ' : '') +
        'Local administration remains available. These controls leave Dynamic DNS alone.'));
    details.append(externalLink('FYGC README on GitHub',readme));
    const credit = element('p','From ','credit');
    credit.append(externalLink('remotetohome.io','https://remotetohome.io/'));
    details.append(credit);
    details.addEventListener('toggle',position);
    return details;
  }
  const seen = new Set();
  function showNotice() {
    const key = 'fygc.notice.' + updates.id;
    if (seen.has(key)) return;
    try { if (localStorage.getItem(key) === 'seen') return; } catch {}
    show('manage');
  }
  function rememberNotice() {
    const key = 'fygc.notice.' + updates.id;
    if (seen.has(key)) return;
    seen.add(key);
    try { localStorage.setItem(key,'seen'); } catch {}
  }
  function updateSummary(body) {
    if (updates.warning === 'firmware') {
      const warning = element('p','A GL.iNet firmware upgrade may affect FYGC. Check the FYGC README before upgrading.','warning');
      warning.append(' ',externalLink('Read the README',readme));
      body.append(warning);
    }
    if (!updates.installed) return;
    const line = element('p','FYGC ' + updates.installed + ' installed','note');
    if (updates.available) {
      line.append(' · ' + updates.available + ' available · ',
        externalLink('Release notes','https://github.com/RemoteToHome-io/gl-fygc-helper/releases/tag/v' + updates.available));
    }
    if (updates.checked) line.append(element('br'), 'Last checked ' + updates.checked);
    body.append(line);
    if (!recoveryReview && updates.mode !== 'manual' && !updates.checked) line.append(element('br'), 'No successful update check yet.');
    if (updates.overdue) body.append(element('p','Daily update check overdue. Check connectivity and save your update preference again.','warning'));
  }
  function updateSettings() {
    const wrapper = element('div','','note');
    const select = element('select');
    select.setAttribute('aria-label','FYGC updates');
    for (const [value,label] of Object.entries(modes)) select.append(new Option(label,value));
    select.value = updates.mode;
    const save = button('Save',() => {
      if (panel.open && screen === 'manage' && panel.contains(save)) request('preferences',select.value);
    });
    const explanation = element('small');
    function describe() {
      save.disabled = select.value === updates.mode && !updates.overdue;
      explanation.textContent = select.value === 'manual' ? 'FYGC checks for updates only when you select Update FYGC.' :
        'FYGC checks GitHub daily and shows firmware warnings here. A red dot signals a warning. Daily checks reveal your public IP address to GitHub and its download providers. They do not send your installed version. ' +
        (select.value === 'automatic' ? 'Signed stable updates install automatically without rebooting. After installation, downloading recovery files reveals the new version to GitHub.' :
          'An amber dot signals an update. You choose when to install it.');
      explanation.textContent += ' In all modes, including Manual, a package install or upgrade may make one attempt to fetch missing or outdated recovery files from GitHub. These requests reveal your installed version and public IP address to GitHub and its download providers. This may be your WAN IP even when a VPN is active.';
    }
    select.addEventListener('change',describe);
    describe();
    const line = element('div','','row settings');
    line.append(select,save);
    wrapper.append(line,explanation);
    return wrapper;
  }
  const repositoryMessages = {
    present:'The repository and its keyring are already configured.',
    older:'A different version of the keyring is installed. FYGC will leave it in place.',
    disabled:'The source is disabled, missing or customized. FYGC will leave it as it is.',
    configured:'The source is configured, but the package manager does not list its keyring. Review the setup instructions before using it.',
    added:'Repository added. You can now choose which plug-ins to install.',
    refresh:'The repository is installed, but FYGC could not confirm the package list refresh. Check your connection and refresh the lists before installing plug-ins.',
    failed:'Setup failed. Check the repository status before trying again.',
    unavailable:'Repository setup is unavailable on this router.',
    invalid:'FYGC could not verify the repository setup. Review the setup instructions.'
  };
  const repositoryLink = () => externalLink('Learn more','https://gl-repo.remotetohome.io/');
  async function repositoryCall(add) {
    try {
      const client = window.$rpcRequest ?? (applications && window.$request);
      const method = add ? 'repository_add' : 'repository_status';
      const args = add ? {confirm:'add_repository_v1'} : {};
      const data = await client.call(window,'call',['sid','fygc',method,args],
        {isCancel:false,timeout:add ? 350000 : 180000});
      if (data?.ok === true && typeof data.repository === 'string') return data.repository;
    } catch {
      // The router may still be processing a write. Never retry it automatically.
    }
  }
  function communityPlugins() {
    const details = element('details','','repository note');
    const result = element('p');
    result.setAttribute('aria-live','polite');
    details.append(element('summary','Community plug-ins (optional)'),
      element('p','The RemoteToHome repository offers additional router plug-ins. FYGC updates work independently.'),
      repositoryLink(),result);
    let sequence = 0;
    details.addEventListener('toggle',async () => {
      const id = ++sequence;
      const current = () => id === sequence && details.open && panel.open && panel.contains(details) &&
        screen === 'manage' && repositoryEligible && !pending && !needsCheck;
      if (!current()) return;
      result.textContent = 'Checking repository status…';
      const status = await repositoryCall(false);
      if (!current()) return;
      if (status === 'absent') {
        const add = button('Add repository',() => {
          if (current() && result.contains(add)) show('repository');
        });
        result.replaceChildren(add);
      } else {
        result.textContent = Object.keys(repositoryMessages).includes(status) && !['added','refresh'].includes(status)
          ? repositoryMessages[status] : 'Could not check repository status. Close this section and reopen it to check again.';
      }
    });
    return details;
  }
  let addingRepository = false;
  let repositoryResult = '';
  async function addRepository() {
    const token = ++generation;
    pending = writing = addingRepository = true;
    show('repository-result');
    const status = await repositoryCall(true);
    pending = writing = addingRepository = false;
    if (token !== generation) {
      screen = 'manage';
      if (dashboard) request('status');
      return;
    }
    repositoryResult = Object.keys(repositoryMessages).includes(status) ? repositoryMessages[status] :
      'FYGC could not confirm the result. Setup may still be running. Wait, then reopen Community plug-ins to check status.';
    if (panel.open) show('repository-result');
  }
  let screen = '';
  const marker = button('', () => open(marker.hasAttribute('data-fygc-replacement') ? 'manage' : 'quick'));
  const menu = button('', () => open('manage'));
  const menuLabel = element('span','Cloud Services');
  menu.append(menuLabel);
  const menuIcon = element('span');
  menuIcon.setAttribute('aria-hidden','true');
  menuIcon.style.cssText = 'display:flex;width:18px;align-items:center';
  menu.prepend(menuIcon);
  for (const b of [marker,menu]) b.setAttribute('aria-haspopup','dialog');
  marker.style.cssText = 'display:grid;place-items:center;flex:none;width:36px;height:36px;' +
    'margin-right:8px;background:transparent;color:var(--icon,#176e78);border:0;cursor:pointer';
  menu.style.cssText = 'display:flex;align-items:center;gap:12px;width:100%;min-height:56px;' +
    'padding:10px 20px;background:transparent;color:var(--text-menu,#d7e7ed);' +
    'border:0;cursor:pointer;text-transform:uppercase;font-family:inherit;font-size:14px;font-weight:400';
  const entry = element('li');
  entry.setAttribute('role','none');
  entry.style.cssText = 'padding:0;list-style:none';
  if (applications) {
    entry.style.background = 'var(--background-submenu,transparent)';
    menu.style.cssText = 'display:flex;align-items:center;justify-content:space-between;width:100%;' +
      'height:40px;padding:0 20px 0 40px;background:transparent;color:var(--text-menu,inherit);font:inherit;' +
      'text-transform:none;cursor:pointer;border:0;box-sizing:border-box';
    menu.append(menuIcon);
  }
  entry.append(menu);
  marker.style.borderRight = '1px solid currentColor';
  marker.style.height = '18px';
  marker.style.padding = '0 16px 0 0';
  marker.style.marginRight = '16px';
  for (const b of [marker,menu]) {
    if (applications && b === menu) {
      b.onmouseenter = () => { b.style.color = 'var(--text-menu-hover,var(--text-menu,inherit))'; };
      b.onmouseleave = () => { b.style.color = 'var(--text-menu,inherit)'; };
      continue;
    }
    b.onmouseenter = () => { b.style.backgroundColor = 'rgba(31,171,165,.16)'; };
    b.onmouseleave = () => { b.style.backgroundColor = 'transparent'; };
  }
  // Some GL headers render a standalone cloud even without the Cloud Services menu.
  // Keep Vue's nodes intact. The rule stops applying as soon as our replacement goes away.
  const headerCloud = '.cloud-services-wrapper.clouds';
  const replacedCloud = '.hd-right > [data-fygc-replacement] ~ ' + headerCloud;
  const headerStyle = element('style',replacedCloud + ', ' + replacedCloud +
    ' + span.divide-right {display:none !important}');
  if (!applications) document.head.append(headerStyle);
  let statusFrom = '';
  let nativeMenu = false;
  let nativeIcon = false;
  let legacySlot = false;
  function indicator(control, title) {
    control.querySelector('[data-fygc-dot]')?.remove();
    if (updates.available || updates.warning) {
      const dot = element('span');
      dot.dataset.fygcDot = updates.warning ? 'warning' : 'update';
      dot.style.cssText = 'position:absolute;width:8px;height:8px;border-radius:50%;' +
        (control === marker ? 'right:12px;top:-2px;' : 'right:10px;top:8px;') +
        (updates.warning ? 'background:#ef394b;box-shadow:0 0 0 1px #811729' :
          'background:#f5ab18;box-shadow:0 0 0 1px #784500');
      control.style.position = 'relative';
      control.append(dot);
      title += updates.warning ? ' · FYGC warning' : ' · FYGC update available';
    }
    control.title = title;
    control.setAttribute('aria-label',title);
  }
  function syncEntry() {
    if (applications) return;
    if (!marker.hasAttribute('data-fygc-replacement')) {
      entry.style.display = '';
      return;
    }
    const box = marker.getBoundingClientRect();
    const reachable = box.width > 0 && box.height > 0 && box.left >= 0 &&
      box.right <= innerWidth && box.top >= 0 && box.bottom <= innerHeight &&
      getComputedStyle(marker).visibility === 'visible' &&
      (marker.checkVisibility?.({opacityProperty:true,checkOpacity:true}) ?? true) &&
      // Our own modal temporarily makes the rest of the dashboard inert.
      (panel.open || marker.contains(document.elementFromPoint(box.left + box.width/2,box.top + box.height/2)));
    entry.style.display = reachable ? 'none' : '';
  }
  function refresh() {
    // Retain only the previous branding during a read. Actions still use the pending state.
    const removed = state === 'removed' || (state === 'loading' && statusFrom === 'removed');
    const distinct = nativeMenu || nativeIcon || !removed;
    const cloud = icon(removed);
    cloud.setAttribute('height','18');
    cloud.setAttribute('width','18');
    if (applications) {
      const replacement = legacySlot && !distinct;
      menuLabel.textContent = replacement ? 'GoodCloud' : 'FYGC Helper';
      menuIcon.replaceChildren();
      if (replacement) menuIcon.append(cloud);
      indicator(menu,menuLabel.textContent + ' · ' + labels[state]);
      return;
    }
    marker.style.display = state === 'loading' && statusFrom === 'loading' ? 'none' : 'grid';
    marker.toggleAttribute('data-fygc-replacement',!distinct);
    menuLabel.textContent = distinct ? 'FYGC Helper' : 'Cloud Services';
    menuIcon.replaceChildren(distinct ? element('span','⚙') : icon(removed));
    const badge = element('span','FYGC');
    badge.style.cssText = 'font:600 11px Arial,sans-serif';
    marker.style.width = distinct ? '52px' : '36px';
    marker.replaceChildren(distinct ? badge : cloud);
    indicator(menu,menuLabel.textContent + ' · ' + labels[state]);
    syncEntry();
    indicator(marker,(distinct ? 'FYGC Helper · ' : 'Cloud Services · FYGC Helper · ') + labels[state]);
  }
  refresh();

  function position() {
    if (!panel.open || screen !== 'quick') return;
    const box = marker.getBoundingClientRect();
    panel.style.left = Math.max(12,Math.min(box.right,innerWidth-12)-panel.offsetWidth)+'px';
    panel.style.top = Math.max(12,Math.min(box.bottom+9,innerHeight-panel.offsetHeight-12))+'px';
  }
  function show(next) {
    if (addingRepository) next = 'repository-result';
    const previousHelp = panel.querySelector('.diagnostic details');
    if (!panel.open) expandedIssue = undefined;
    else if (previousHelp) expandedIssue = previousHelp.open ? previousHelp.dataset.issue : undefined;
    else if (screen !== 'manage' && screen !== 'quick') expandedIssue = undefined;
    screen = next;
    panel.classList.toggle('quick',next === 'quick');
    panel.removeAttribute('style');
    const head = element('header');
    const close = button('×', () => panel.close(), 'close');
    close.setAttribute('aria-label','Close');
    head.append(element('strong','FYGC Helper'),close);
    const body = element('main');
    const footer = element('footer');
    const title = element('h2');
    title.id = 'title';
    const row = element('div','','row');
    const glyph = element('div','','glyph');
    const removed = state === 'removed';
    glyph.append(icon(removed));
    row.append(glyph,title);
    body.append(row);
    const back = () => show('manage');
    if (next === 'manage' || next === 'quick') {
      title.textContent = problem && ['error','partial','uncertain','none'].includes(state)
        ? problems[problem][1] : labels[state];
      title.setAttribute('aria-live','polite');
      if (notice) body.append(element('p',notice));
      if (scanNotice) body.append(element('p',scanNotice,'note'));
      if (checkpointPending) {
        const files = checkpointFiles === 'present' ? 'GoodCloud files are present again. '
          : checkpointFiles === 'removed' ? 'GoodCloud files appear to be removed. '
          : 'FYGC could not confirm whether GoodCloud is still removed. ';
        const note = element('p',files + 'An unfinished recovery file may have stopped automatic removal. Leave FYGC installed and postpone firmware upgrades. See ','warning');
        note.append(externalLink('help for a pending checkpoint',project + '/blob/main/docs/troubleshooting.md#pending-checkpoint'),'.');
        body.append(note);
      }
      if (problem === 'scan_review') body.append(element('p','SHA-256 ' + choices['isolate-scan'],'note'));
      if (problem === 'schedule_conflict' && !notice.includes(messages.schedule_conflict)) body.append(element('p',messages.schedule_conflict));
      if (problem === 'permissions') body.append(element('p',
        'After a firmware upgrade, FYGC found changed folder permissions. GoodCloud may be back. ' +
        (choices['repair-permissions'] ? 'Select Repair permissions and reapply to review the change.'
          : 'FYGC cannot safely offer repair. Leave FYGC installed and select Report an issue on GitHub below.')));
      if (problem === 'partial') body.append(element('p',
        'FYGC could not confirm whether all cloud components are installed or removed. Select Check status.'));
      if (problem === 'removing' || problem === 'restoring') {
        const advice = [];
        if (firmwareDefaults && problem === 'removing' && choices['resume-removal'])
          advice.push('Removal cannot be undone midway. FYGC may resume it at startup.');
        if (choices['resume-removal']) advice.push('Resume removal finishes removing GoodCloud.');
        if (choices['rollback-removal']) advice.push('Restore GoodCloud puts it back.');
        if (choices['retry-restore']) advice.push('Select Retry restoration to finish restoring GoodCloud.');
        body.append(element('p', (problem === 'removing'
          ? 'Some cloud components may still be installed. ' : 'Some cloud components may still be missing. ') +
          (pendingLinks ? 'FYGC stopped before saving your choice of firmware startup defaults. GoodCloud is still removed. Open Troubleshooting below to cancel or retry.' :
            firmwareLinks ? 'You chose firmware startup defaults on the command line. Follow the steps below in Troubleshooting to finish restoring with those defaults.' :
            recordedEngine ? 'A different FYGC version (' + recordedEngine + ') started this change. The dashboard cannot safely continue it. Select Report an issue on GitHub below.' :
            advice.length ? 'Connect by Wi-Fi or Ethernet first. ' + advice.join(' ') :
            firmwareDefaults && problem === 'removing' ?
              (blockedInterface ? 'The network interface ' + blockedInterface + ' is still present. Another service may be using it. ' +
                'Do not delete or rename it. Wait a moment. ' : '') +
              'Select Check status. If Resume removal is still missing, select Report an issue on GitHub.' :
              'Select Check status.') +
          ' Leave FYGC installed. Wait to upgrade firmware until recovery finishes.'));
      }
      if (problem === 'running') body.append(element('p', 'Stopping the program can disconnect a tunnel. Connect by Wi-Fi or Ethernet first. ' +
        (choices['stop-review'] || choices['disable-review'] ? 'Review the stop options below before confirming.'
          : 'FYGC cannot safely stop it here. Select Report an issue on GitHub below.')));
      if (problem === 'boot') body.append(element('p', choices['finish-disable']
        ? 'Select Finish disabling startup to review the remaining startup link.'
        : 'A link alone does not mean the program is running. Select Report an issue on GitHub for help.'));
      if (evidence.length) showEvidence(body);
      if (retained.length) {
        body.append(element('p','FYGC found unfamiliar code in an older backup and kept it in /etc/gl-fygc-evidence for review. It was never restored. A firmware change can explain a different checksum. Investigate before deleting the copy.','warning'));
        for (const [hash,path] of retained) body.append(checksumControl(path,hash));
      }
      if (archived) body.append(element('p',archiveNotice,'warning'));
      if (archiveRequired && archived) body.append(element('p','Restore cannot overwrite an existing archive. Leave FYGC installed and select Report an issue on GitHub below.','warning'));
      if (recoveryNotice && state !== 'error') body.append(element('p',
        next === 'quick' && (removed || state === 'stock')
          ? 'Select Manage GoodCloud to review the package and offline installer status.' : recoveryNotice,'warning'));
      updateSummary(body);
      if (removed || state === 'stock') {
        if (!checkpointPending || recoveryReview) body.append(element('p',removed
          ? recoveryReview ? reviewMessage : 'FYGC removed cloud management. You can restore it from the firmware on this router.'
          : 'The cloud components are present. Individual services may be disabled.'));
        if (next === 'quick') {
          footer.append(button('Manage GoodCloud',back,'primary'));
        } else {
          const list = element('ul');
          for (const name of components) {
            const li = element('li',name);
            li.append(element('span',removed ? 'Removed' : 'Installed'));
            list.append(li);
          }
          if (components.length) body.append(list);
          body.append(element('p','Dynamic DNS stays unchanged.'));
          if (firmwareDefaults) body.append(element('p','Restore GoodCloud uses firmware defaults. Restore before downgrading FYGC or removal may stop persisting.','note'));
          if (updatable) {
            const update = button('Update FYGC',() => {
              if (panel.open && screen === 'manage' && panel.contains(update) && updatable) request('update');
            });
            const line = element('div','','row note');
            line.append(update,element('small','Check for and install signed FYGC updates before upgrading router firmware.'));
            body.append(line);
            if (updates.mode) body.append(updateSettings());
          } else if (restricted && ['notify','automatic'].includes(updates.mode)) {
            const stop = button('Stop daily checks',() => {
              if (panel.open && screen === 'manage' && panel.contains(stop)) request('preferences','manual');
            });
            body.append(element('p','FYGC updates: ' + modes[updates.mode] + '.'),stop);
          }
          if (repositoryEligible) body.append(communityPlugins());
          if (notice === reloadNotice) footer.append(button('Reload admin page', () => {
            if (applications && removed && /^#\/cloud(?:[/?]|$)/.test(location.hash)) {
              history.replaceState(history.state,'','#/internet');
            }
            location.reload();
          }));
          if (packaged && !checkpointPending && !recoveryReview && !brokenRegistration) {
            footer.append(button('Delete plugin',() => show('delete'),'delete'));
          }
          if (recoveryReview || checkpointPending) {
            footer.append(button('Check status',() => request('status'),'primary'));
          } else if (preparation) {
            body.append(element('p','FYGC needs to restrict who can change /etc before removal. Select Prepare permissions to review the change.'));
            footer.append(button('Prepare permissions',() => show('prepare'),'primary'));
          } else footer.append(button(removed ? 'Restore GoodCloud' : 'Remove GoodCloud',
            () => show(removed ? 'restore' : 'remove'),'primary'));
        }
      } else if (state === 'updated') {
        footer.append(button('Reload admin page',() => location.reload(),'primary'));
      } else if (!pending) {
        if (['partial','removing','restoring'].includes(problem) && !Object.keys(choices).length)
          body.append(element('p','If no recovery option appears, do not uninstall or reinstall FYGC. Select Report an issue on GitHub below to ask the FYGC maintainers for help.'));
        if (state === 'none') body.append(element('p','This does not confirm removal. Select Check status. If nothing is detected, select Report an issue on GitHub and include your model and firmware.'));
        footer.append(button('Check status',() => request('status'),'primary'));
      } else {
        body.append(element('p', writing
          ? 'A change is running. Keep this tab open and avoid reloading until it finishes.'
          : 'Reading the current installation and service state.'));
      }
      if (problem && !pending) {
        if (problem === 'scan_review') footer.prepend(button('Cancel',() => panel.close()));
        recoveryButtons(body);
        body.append(diagnostics(problem));
      } else if (!pending && retainedScan && state === 'removed') {
        body.append(reportLink());
      }
      if (!pending) expandedIssue = undefined;
      const help = documentation();
      help.open = !!panel.querySelector('details.note:not(.repository)[open]');
      body.append(help);
    } else if (next === 'repository') {
      title.textContent = 'Add the RemoteToHome repository?';
      body.append(element('p','This installs a keyring and adds a third-party software source. Continue only if you trust RemoteToHome to provide software for your router.'),
        element('p','Some versions of opkg may skip package index signature checks.','warning'),
        element('p','The router will refresh package lists from all configured sources and may download and install a newer keyring. Each provider can see your public IP address. You choose which plug-ins to install.'),
        element('p','The repository and its keys remain if you delete FYGC. FYGC updates work independently.'),
        repositoryLink());
      const confirm = button('Confirm addition',() => {
        if (panel.open && screen === next && panel.contains(confirm) && repositoryEligible &&
            !pending && !writing && !needsCheck && dashboard) addRepository();
      },'primary');
      footer.append(button('Cancel',back),confirm);
    } else if (next === 'repository-result') {
      title.textContent = addingRepository ? 'Adding repository…' : 'Community plug-ins';
      title.setAttribute('aria-live','polite');
      body.append(element('p',addingRepository ? 'This can take several minutes. Keep this tab open until setup finishes.' : repositoryResult));
      if (!addingRepository) {
        body.append(repositoryLink());
        footer.append(button('Back to FYGC',() => open('manage'),'primary'));
      }
    } else if (Object.prototype.hasOwnProperty.call(recoveryActions,next)) {
      const [label,explanation] = recoveryActions[next];
      const approval = choices[next];
      title.textContent = label + '?';
      body.append(element('p',firmwareDefaults && next === 'resume-removal'
        ? 'Finish removing cloud components and their local settings. To restore disabled defaults, finish removal first.' : explanation));
      if (next === 'isolate-scan') body.append(element('p','The backup in /etc/gl-fygc-scan/ stays on the router after FYGC is deleted. Keep it private. SHA-256 ' + approval));
      if (next === 'disable-review' || next === 'finish-disable') body.append(element('p','The link backup stays in /etc/gl-fygc-disabled/ after FYGC is deleted.'));
      if (evidence.length) showEvidence(body);
      const confirm = button('Confirm action',() => {
        if (!panel.open || screen !== next || !panel.contains(confirm) || pending || needsCheck ||
            !isDigest(approval) || approval !== choices[next]) return;
        screen = 'manage';
        request('recover',next);
      },'danger');
      footer.append(button('Cancel',back),confirm);
    } else if (next === 'delete') {
      if (archived) body.append(element('p',archiveNotice,'warning'));
      const original = state;
      title.textContent = 'Delete FYGC Helper?';
      body.append(element('p','This removes the FYGC menu, dashboard controls, scheduled update checks and startup protection.'),
        element('p',removed
          ? 'GoodCloud stays removed on this firmware. An upgrade or reinstall can bring it back, even with Keep Settings enabled. FYGC will no longer remove it automatically.'
          : 'GoodCloud stays installed. Its service settings will not change.'));
      body.append(element('p','If FYGC backed up a scan or startup link, the private copies in /etc/gl-fygc-scan/ and /etc/gl-fygc-disabled/ stay on the router.'));
      if (!removed && !nativeMenu) {
        body.append(element('p','Reload the admin page after deletion to see the original GoodCloud menu.'));
      }
      if (removed) {
        body.append(element('p','To restore GoodCloud now, cancel and choose Restore GoodCloud first. Private recovery files stay on the router. The first-install script refuses to overwrite them. If you plan to reinstall, ask for help first.'),reportLink());
      }
      footer.append(button('Cancel',back),button('Delete FYGC Helper',() => {
        if (!panel.open || screen !== next || pending || !packaged || checkpointPending || recoveryReview || brokenRegistration ||
            original !== state || !['removed','stock'].includes(state)) return;
        screen = 'manage';
        request('delete');
      },'danger'));
    } else {
      const restore = next === 'restore';
      const prepare = next === 'prepare';
      if (prepare) {
        title.textContent = 'Prepare permissions?';
        body.append(element('p','FYGC removes group write permission from /etc only (0775 to 0755). Files and folders inside it keep their permissions.'),
          element('p','This change stays in place after you restore GoodCloud. While GoodCloud is removed, FYGC may repeat the change if a Keep Settings upgrade sets /etc to 0775 again.'),
          element('p','Removing GoodCloud requires a separate confirmation. If your router is linked to a GoodCloud account, review the removal guidance first.'),
          externalLink('FYGC README · Before removal', project + '#before-removal'));
      } else {
        title.textContent = restore ? 'Restore GoodCloud?' : 'Remove GoodCloud?';
        body.append(element('p', restore
          ? firmwareDefaults ? 'Restore the cloud files and default settings from the current firmware. Remote access stays off. FYGC does not recover your previous settings or enable remote terminal or alarm startup.'
            : 'Restore the cloud files and stop automatic removal. FYGC leaves the service switches it disabled off. Review them before enabling access.'
          : 'This removes ' + (components.join(', ') || 'cloud management') +
            '. Cloud connections will stop. FYGC discards settings in the cloud files it removes. Removal cannot be undone midway and may resume at startup. Restore uses firmware defaults with remote access off. Continue only if you can reach the router locally. After a supported upgrade with Keep Settings, FYGC can repeat removal even if the account is still linked and may remove group write access from /etc only (0775 to 0755). Files and folders inside keep their permissions. Restoring GoodCloud leaves 0755 in place.'));
        body.append(element('p','Removing GoodCloud from your device does not remove an existing account binding in the online GoodCloud platform. Enabling GoodCloud again may reconnect it to the previously linked account.'));
        if (!restore) {
          if (components.includes('GoodPAS (AstroWarp)')) body.append(element('p',removalChecks,'note'));
          if (meshActive) body.append(element('p','Mesh is on. FYGC leaves local mesh settings unchanged. GoodCloud will no longer receive mesh updates.','note'));
        }
      }
      if (restore && startupDefaults) {
        const note = element('p','Your recovery record has no startup links for GoodCloud or Site-to-Site. Restore will put the files back without adding those links. To use both firmware startup defaults, cancel and follow the ','warning');
        note.append(externalLink('recovery guide',project + '/blob/main/docs/troubleshooting.md#restoring-startup-defaults'),'.');
        body.append(note);
      }
      if (restore && archiveRequired) body.append(element('p','FYGC will keep your current tunnel settings and save the old recovery files in /etc/gl-fygc-conflicts/. They may contain credentials and will remain after you delete FYGC.','warning'));
      if (next === 'remove' && evidence.length) showEvidence(body);
      const confirm = prepare ? 'Confirm permissions' : restore ? 'Confirm restore' : 'Confirm removal';
      footer.append(button('Cancel',back),button(confirm,() => {
        if (!panel.open || screen !== next || pending || checkpointPending || recoveryReview || prepare !== preparation || state !== (restore ? 'removed' : 'stock')) return;
        screen = 'manage';
        request(next);
      },restore ? 'primary' : 'danger'));
    }
    panel.replaceChildren(head,body,footer);
    if (!panel.open) panel.showModal();
    if (updates.id && (next === 'manage' || next === 'quick')) rememberNotice();
    position();
    close.focus({preventScroll:true});
  }

  panel.addEventListener('click', e => {
    if (e.target !== panel) return;
    const b = panel.getBoundingClientRect();
    if (e.clientX < b.left || e.clientX > b.right || e.clientY < b.top || e.clientY > b.bottom)
      panel.close();
  });
  function onResize() {
    position();
    syncEntry();
  }
  // Only read router status. Never replace a user's dialog or retry an uncertain action.
  let lastReturn = -Infinity;
  function onReturn() {
    if (!document.hidden && dashboard && !panel.open && !needsCheck && !pending && !writing &&
        state !== 'updated' && navigator.onLine !== false && performance.now()-lastReturn >= 60000) {
      lastReturn = performance.now();
      request('status');
    }
  }
  const sizeObserver = !applications && window.ResizeObserver ? new ResizeObserver(syncEntry) : null;
  sizeObserver?.observe(marker);
  const intersection = !applications && window.IntersectionObserver ?
    new IntersectionObserver(syncEntry,{threshold:[0,1]}) : null;
  intersection?.observe(marker);
  const headerObserver = applications ? null : new MutationObserver(syncEntry);
  panel.addEventListener('close',syncEntry);
  window.addEventListener('resize',onResize);
  document.addEventListener('visibilitychange',onReturn);
  function mountApplications(nav) {
    // 4.5 has the Applications icon but no menu test IDs. Never infer the
    // parent from a translated label or from the order of the submenus.
    let parent = nav.querySelector('[data-testid="navbar.applications.button"]');
    const byIcon = !parent;
    if (byIcon) {
      const icons = nav.querySelectorAll(
        ':scope > .el-submenu:not([data-testid]) > .el-submenu__title > .icon-application');
      if (icons.length === 1) parent = icons[0].closest('.el-submenu');
    }
    const group = parent?.querySelector('.el-menu-item-group > ul');
    if (!group) {
      entry.remove();
      return;
    }
    const rows = [...group.children].filter(row => row !== entry);
    // On older builds these labels only refine placement. When translated
    // anchors are unavailable the control goes at the end of Applications.
    const find = (name, label) =>
      rows.find(row => row.dataset.testid === 'navbar.applications.' + name + '.button') ||
      (byIcon && rows.find(row => row.classList.contains('el-menu-item') &&
        (row.querySelector('.menu-title') || row).textContent.trim() === label));
    const cloud = find('cloud', 'GoodCloud');
    const previous = cloud || find('dynamicdns', 'Dynamic DNS');
    const storage = find('nasview', 'Network Storage');
    const hasSlot = byIcon || !!(previous || storage);
    if (nativeMenu !== !!cloud || legacySlot !== hasSlot) {
      nativeMenu = !!cloud;
      legacySlot = hasSlot;
      refresh();
    }
    const anchor = previous ? rows[rows.indexOf(previous)+1] : storage;
    if (entry.parentNode !== group || entry.nextElementSibling !== (anchor || null)) {
      const ref = rows.find(row => !row.classList.contains('is-active')) || rows[0];
      if (ref) {
        const css = getComputedStyle(ref);
        for (const key of ['fontFamily','fontSize','fontWeight','lineHeight','letterSpacing',
                           'paddingLeft','paddingRight','height']) menu.style[key] = css[key];
      }
      group.insertBefore(entry,anchor || null);
    }
  }
  function mount() {
    const home = document.querySelector('#app .home-wrapper');
    const header = home?.querySelector('.header-container .hd-wrapper .hd-right');
    const nav = home?.querySelector('.menu-container .aside-wrapper > .el-menu');
    const current = (nav || (!applications && header)) ? home : null;
    if (dashboard !== current) {
      if (dashboard) {
        loginEpoch++;
        loginRead = undefined;
      }
      dashboard = current;
      statusFrom = '';
      generation++;
      problem = ''; choices = {}; device = {}; scanNotice = ''; retainedScan = meshActive = false;
      pending = writing;
      components = [];
      evidence = [];
      otherComponentsRemoved = false;
      retained = [];
      running = boot = shutdown = archived = archiveRequired = false;
      preparation = false;
      checkpointFiles = '';
      firmwareDefaults = checkpointPending = startupDefaults = pendingLinks = firmwareLinks = false; recordedEngine = ''; recoveryReview = false;
      brokenRegistration = false;
      restricted = false;
      packaged = false;
      repositoryEligible = false;
      updatable = false;
      updates = {};
      recoveryNotice = '';
      if (state !== 'updated') {
        state = writing ? 'writing' : needsCheck ? 'uncertain' : 'loading';
        notice = '';
        if (needsCheck && !writing) {
          if (updateStops[needsCheck]) {
            state = needsCheck === 'busy' ? 'busy' : 'error';
            problem = needsCheck === 'refused' ? 'update_refused' : needsCheck;
            notice = updateStops[needsCheck];
          } else {
            problem = needsCheck === 'update' ? 'update_uncertain' : 'uncertain';
            notice = pendingNotice();
          }
        }
      }
      panel.close();
      refresh();
      if (current && !needsCheck && !writing) request('status');
    }
    if (!current) {
      panel.close();
      headerObserver?.disconnect();
      marker.remove();
      entry.remove();
      return;
    }
    if (applications) return mountApplications(nav);
    if (marker.parentNode !== (header || null)) {
      headerObserver.disconnect();
      for (let node = header; node; node = node.parentElement)
        headerObserver.observe(node,{attributes:true,attributeFilter:['class','style','hidden','inert']});
      if (header) header.prepend(marker);
      else marker.remove();
      syncEntry();
    }
    if (!nav) entry.remove();
    const items = [...(nav?.children || [])].filter(item => item !== entry);
    // GL can populate either control asynchronously, including after a restore.
    const vendorMenu = items.some(item => item.querySelector('.icon-cloud-services') ||
      (item.querySelector('.menu-title') || item).textContent.trim().toUpperCase() === 'CLOUD SERVICES');
    const vendorIcon = [...(header?.querySelectorAll('.cloud-entry, .icon-cloud-services') || [])].some(node => {
      const wrapper = node.closest(headerCloud);
      return !wrapper || wrapper.parentNode !== header;
    });
    if (nativeMenu !== vendorMenu || nativeIcon !== vendorIcon) {
      nativeMenu = vendorMenu;
      nativeIcon = vendorIcon;
      refresh();
    }
    if (!nav) return;
    const vpn = items.find(item => item.querySelector('.icon-vpn') ||
      (item.querySelector('.menu-title') || item).textContent.trim().toUpperCase() === 'VPN');
    const clients = items.find(item => item.textContent.trim().toUpperCase() === 'CLIENTS');
    const anchor = vpn || (clients ? items[items.indexOf(clients)+1] : null) || null;
    if (entry.parentNode !== nav || entry.nextElementSibling !== anchor) {
      const ref = nav.querySelector('.el-submenu__title, .el-menu-item');
      if (ref) {
        const css = getComputedStyle(ref);
        for (const key of ['fontFamily','fontSize','fontWeight','letterSpacing']) {
          menu.style[key] = css[key];
        }
      }
      nav.insertBefore(entry,anchor);
    }
    syncEntry();
  }
  // The router can replace the whole app element during startup or logout.
  const observer = new MutationObserver(mount);
  observer.observe(document.body,{childList:true,subtree:true});
  mount();
})();
