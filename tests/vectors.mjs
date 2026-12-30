export function* cases() {
  // Rendering inputs include unusual path and flag strings. No command is executed.
  const W = { _tag: 'Workspace' };
  const P = (name) => ({ _tag: 'Package', name });
  const M = (path) => ({ _tag: 'Manifest', path });
  const row = (rule, mode, opts, selection, windows) => ({
    rule, mode, opts: structuredClone(opts), selection: { ...selection }, windows,
  });
  const few = [W, P('core'), M('crates/core/Cargo.toml')];
  const selections = [
    W, P('core'), P('naïve-包'), P(' spaced name '), P('--workspace'),
    M('Cargo.toml'), M('crates/core/Cargo.toml'), M('/Cargo.toml'), M('//Cargo.toml'),
    M('/abs/app/Cargo.toml'), M('./Cargo.toml'), M('../up/Cargo.toml'),
    M('crates//gap/Cargo.toml'), M('crates/trailing/'), M('crates\\win\\Cargo.toml'),
    M('dir with space/Cargo.toml'), M('crates/ünï-包-🦀/Cargo.toml'),
    M('\tlead/new\nline/Cargo.toml'),
  ];
  const modes = ['check', 'write', 'execute'];
  const binRules = ['build', 'test', 'nextest', 'clippy'];
  const flags = {
    build: ['lib', 'allTargets', 'allFeatures', 'locked', 'offline'],
    test: ['lib', 'allTargets', 'allFeatures', 'noRun', 'locked', 'offline'],
    nextest: ['lib', 'allTargets', 'allFeatures', 'noRun', 'locked', 'offline'],
    clippy: ['lib', 'allTargets', 'allFeatures', 'locked', 'offline', 'denyWarnings'],
    doc: ['allFeatures', 'locked', 'offline'],
  };
  let n = 0;

  // Exercise every rule, mode and selection with minimal options.
  for (const rule of ['fetch', 'build', 'test', 'nextest', 'clippy', 'fmt', 'doc', 'deny']) {
    for (const mode of modes) for (const selection of selections) {
      yield row(rule, mode, rule === 'deny' ? { config: 'deny.toml' } : {}, selection, n++ % 2 === 1);
    }
  }

  // Include every true subset, with the rest either missing or explicitly false.
  n = 0;
  for (const [rule, names] of Object.entries(flags)) {
    for (let mask = 0; mask < 1 << names.length; mask++) for (const explicit of [false, true]) {
      const opts = rule === 'doc' ? {} : { bins: ['tool', 'app'] };
      opts.features = ['b', 'a'];
      names.forEach((name, bit) => {
        if (mask & (1 << bit)) opts[name] = true;
        else if (explicit) opts[name] = false;
      });
      yield row(rule, 'execute', opts, few[n % 3], ((n >> 1) & 1) === 1);
      n++;
    }
  }

  // Build profile x target x host. undefined means the field is omitted.
  const profiles = [
    undefined, 'dev', 'test', 'bench', 'release', 'dist',
    'debug', 'Release', 'release ', ' dev', 'профиль', 'my profile',
  ];
  const targets = [
    undefined, 'x86_64-pc-windows-msvc', 'x86_64-pc-windows-gnu', 'aarch64-pc-windows-gnullvm',
    'x86_64-windows', 'custom-target-windows', '-windows', 'windows', 'windows-msvc',
    'x86_64-pc-windows-', 'x86_64-pc-windowsish-gnu', 'x86_64-pc-Windows-msvc',
    'x86_64-windows ', 'mywindows-gnu', 'x86_64_windows_msvc', 'x86_64-unknown-linux-gnu',
    'aarch64-apple-darwin', 'wasm32-unknown-unknown', 'цель-windows', 'my target',
  ];
  const buildOpts = (bins, profile, target) => ({
    bins,
    ...(profile === undefined ? {} : { profile }),
    ...(target === undefined ? {} : { target }),
  });
  for (let p = 0; p < profiles.length; p++) for (let t = 0; t < targets.length; t++) {
    for (const windows of [false, true]) {
      yield row('build', 'execute', buildOpts(['app', 'app.exe'], profiles[p], targets[t]), few[(p + t) % 3], windows);
    }
  }

  // Check paths for every selection shape with bins.
  for (const selection of selections) for (const profile of [undefined, 'release']) {
    for (const target of [undefined, 'x86_64-pc-windows-msvc', 'x86_64-unknown-linux-gnu']) {
      for (const windows of [false, true]) {
        yield row('build', 'execute', buildOpts(['cli', '工具'], profile, target), selection, windows);
      }
    }
  }

  // Check list order, duplicates, embedded commas, whitespace, Unicode normalization.
  const lists = [
    [], ['a'], ['a', 'b'], ['b', 'a'], ['a', 'a'], ['a,b'], ['a', 'b,c'], ['a,b', 'c'],
    ['dep/feat', 'dep?/feat'], [' lead', 'trail '], ['two words', 'tab\there', 'line\nbreak'],
    ['é', 'e\u0301'], ['🦀', '包', 'עברית'], ['--lib', '-p'], ['Z', 'a', '_', '10', '9'],
    ["quote's", '"dq"', '$HOME', 'a\\b'], [' '], ['dir/app', 'app.exe'],
  ];
  n = 0;
  for (const rule of binRules) for (const list of lists) {
    for (const windows of [false, true]) yield row(rule, 'execute', { bins: list }, few[n % 3], windows);
    yield row(rule, 'execute', { bins: list, features: [...list].reverse() }, few[n % 3], n % 2 === 1);
    n++;
  }
  for (const rule of Object.keys(flags)) for (const list of lists) {
    yield row(rule, 'execute', { features: list }, few[n % 3], n % 2 === 1);
    n++;
  }

  // Vary the toolchain, mode and selection for fmt.
  for (const toolchain of [
    'stable', 'nightly', 'nightly-2026-01-01', '1.91.0', '+nightly',
    'ночной', 'my toolchain', ' nightly ', 'stable-x86_64-pc-windows-msvc',
  ]) for (const mode of modes) for (const selection of few) {
    yield row('fmt', mode, { toolchain }, selection, n++ % 2 === 1);
  }

  // The deny config string becomes a { path } object in the reference.
  for (const config of [
    'config/deny.toml', './deny.toml', '/abs/deny.toml', '../deny.toml', 'dir with space/deny.toml',
    'конфиг/拒否-🦀.toml', '--config', 'check', ' deny.toml ', 'a\\deny.toml',
  ]) for (const selection of few) {
    yield row('deny', modes[n % 3], { config }, selection, n % 2 === 1);
    n++;
  }

  // Insert identical options in original, reversed and rotated order.
  for (const [rule, names] of Object.entries(flags)) {
    const entries = names.map((name) => [name, name !== 'allFeatures']);
    entries.push(['features', ['z', 'a', 'm']]);
    if (rule !== 'doc') entries.push(['bins', ['second', 'first']]);
    if (rule === 'build') entries.push(['profile', 'bench'], ['target', 'x86_64-pc-windows-msvc']);
    const half = entries.length >> 1;
    const orders = [entries, [...entries].reverse(), [...entries.slice(half), ...entries.slice(0, half)]];
    for (const order of orders) for (const selection of few) {
      yield row(rule, 'execute', Object.fromEntries(order), selection, false);
    }
  }
}
