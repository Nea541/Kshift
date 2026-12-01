import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { copyFileSync, existsSync, mkdirSync, readFileSync, statSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { spawnSync } from 'node:child_process'
import test from 'node:test'

const REPO = resolve(import.meta.dirname, '../..')
const TOOL = join(REPO, 'release/tools/kshift-release.mjs')
const RUNTIME_EVIDENCE_TOOL = join(REPO, 'release/tools/runtime-evidence.mjs')
const COMMIT = 'a'.repeat(40)
const DIGEST = 'b'.repeat(64)

function run(args, expected = 0) {
  const result = spawnSync(process.execPath, [TOOL, ...args], {
    cwd: REPO,
    encoding: 'utf8',
  })
  assert.equal(
    result.status,
    expected,
    `unexpected exit ${result.status}\nstdout=${result.stdout}\nstderr=${result.stderr}`,
  )
  return result
}

function runRuntimeEvidence(args, expected = 0) {
  const result = spawnSync(process.execPath, [RUNTIME_EVIDENCE_TOOL, ...args], {
    cwd: REPO,
    encoding: 'utf8',
  })
  assert.equal(
    result.status,
    expected,
    `unexpected exit ${result.status}\nstdout=${result.stdout}\nstderr=${result.stderr}`,
  )
  return result
}

function writeJson(path, value) {
  writeFileSync(path, `${JSON.stringify(value, null, 2)}\n`)
}

function tempRoot() {
  const root = join(tmpdir(), `kshift-release-test-${process.pid}-${Math.random().toString(16).slice(2)}`)
  mkdirSync(root, { recursive: true })
  return root
}

function approvedPolicy(root) {
  const path = join(root, 'policy.json')
  writeJson(path, {
    schema_version: '1',
    decision_status: 'approved',
    decision_owner: 'test',
    decision_deadline: '2026-11-20',
    stable_required_platforms: ['server', 'macos', 'source'],
    stable_required_roles: {
      server: ['server-bundle'],
      macos: ['application'],
      source: ['source'],
    },
    stable_required_gates: {
      server: ['build', 'health'],
      macos: ['build', 'signature'],
      source: ['source-archive'],
    },
    stable_signing: {
      server: ['not-applicable'],
      macos: ['ad-hoc', 'signed', 'notarized'],
      source: ['not-applicable'],
    },
    stable_signing_global: ['ad-hoc', 'signed'],
  })
  return path
}

function candidate(root, channel = 'stable') {
  const path = join(root, `${channel}-candidate.json`)
  writeJson(path, {
    schema_version: '1',
    product: 'Kshift',
    version: '0.1.0',
    channel,
    source_commit: COMMIT,
    tag: channel === 'preview' ? 'v0.1.0-preview.1' : 'v0.1.0',
    minimum_os: { macos: '26.0', ios: '26.0' },
    database: {
      engine: 'postgresql',
      major: 18,
      exact_version: '18.7',
      schema_version: '0003',
      migration_digest: DIGEST,
    },
    provenance: {
      workflow: 'release-orchestrate.yml',
      run_id: '1001',
      run_attempt: 1,
      artifact_id: 'release-candidate-1001',
    },
    rollback: {
      strategy: 'new-patch-release',
      notes: 'Publish a new patch release.',
    },
    required_platforms: channel === 'stable' ? ['server', 'macos', 'source'] : ['server', 'macos', 'ios', 'source'],
    limitations: ['Internal network only.'],
  })
  return path
}

function fragment(root, platform, options = {}) {
  const platformDir = join(root, `${platform}-assets`)
  mkdirSync(platformDir, { recursive: true })
  const assetName = options.assetName ?? `kshift-0.1.0-${platform}.bin`
  writeFileSync(join(platformDir, assetName), `fixture-${platform}`)
  const gates = (options.gates ?? ['build']).map((name) => ({
    name,
    status: options.gateStatus ?? 'passed',
    evidence: `${name} evidence`,
  }))
  const extraAssets = (options.extraAssets ?? []).map((asset) => {
    writeFileSync(join(platformDir, asset.name), `fixture-${asset.name}`)
    return {
      name: asset.name,
      platform,
      architecture: 'arm64',
      role: asset.role,
      signing_status: asset.signingStatus,
    }
  })
  const spec = {
    schema_version: '1',
    product: 'Kshift',
    version: '0.1.0',
    channel: options.channel ?? 'stable',
    source_commit: options.sourceCommit ?? COMMIT,
    platform,
    architecture: 'arm64',
    signing: {
      status: options.signingStatus ?? 'unsigned',
      identity: options.signingStatus === 'signed' ? 'developer-id-digest' : null,
      notarization: options.notarization ?? (options.signingStatus === 'signed' ? 'passed' : 'not-requested'),
    },
    provenance: {
      workflow: `release-platform-${platform}.yml`,
      run_id: '1002',
      run_attempt: 1,
      artifact_id: `release-fragment-${platform}`,
    },
    assets: [
      {
        name: assetName,
        platform,
        architecture: 'arm64',
        role: options.role,
        signing_status: options.assetSigningStatus ?? options.signingStatus ?? 'unsigned',
      },
      ...extraAssets,
    ],
    gates,
    limitations: [],
  }
  const specPath = join(root, `${platform}.spec.json`)
  writeJson(specPath, spec)
  run(['fragment', '--spec', specPath, '--assets-dir', platformDir, '--output', join(root, `${platform}.fragment.json`)])
}

function completeCandidate(root, policy, macosSigning = 'signed', expectedMergeStatus = 0, options = {}) {
  const candidatePath = candidate(root, 'stable')
  const specs = {
    server: { role: 'server-bundle', signingStatus: 'unsigned', assetSigningStatus: 'not-applicable', gates: ['build', 'health'] },
    macos: {
      role: 'application',
      signingStatus: macosSigning,
      assetSigningStatus: macosSigning,
      gates: ['build', 'signature'],
      extraAssets: options.macosExtraAssets,
    },
    source: { role: 'source', signingStatus: 'unsigned', assetSigningStatus: 'not-applicable', gates: ['source-archive'] },
  }
  for (const [platform, options] of Object.entries(specs)) fragment(root, platform, options)
  const sbom = join(root, 'sbom.spdx.json')
  writeFileSync(sbom, '{"spdxVersion":"SPDX-2.3"}\n')
  const notes = join(root, 'release-notes.md')
  writeFileSync(notes, '# Kshift 0.1.0\n')
  const manifest = join(root, 'release-manifest.json')
  const result = run([
    'merge',
    '--candidate', candidatePath,
    '--fragments-dir', root,
    '--sbom', sbom,
    '--notes', notes,
    '--output', manifest,
    '--mode', 'stable',
    '--policy', policy,
  ], expectedMergeStatus)
  return expectedMergeStatus === 0 ? manifest : result
}

function flattenAssets(root, manifest) {
  const releaseAssets = join(root, 'release-assets')
  mkdirSync(releaseAssets, { recursive: true })
  for (const asset of manifest.assets) {
    const candidates = [
      ...['server', 'macos', 'ios', 'source'].map((platform) => join(root, `${platform}-assets`, asset.name)),
      join(root, asset.name),
    ]
    const source = candidates.find((path) => {
      try {
        statSync(path)
        return true
      } catch {
        return false
      }
    })
    assert.ok(source, `missing source for ${asset.name}`)
    writeFileSync(join(releaseAssets, asset.name), readFileSync(source))
  }
  return releaseAssets
}

test('repository policy permits ad-hoc macOS without notarization', () => {
  const policy = JSON.parse(readFileSync(join(REPO, 'release/policy.json'), 'utf8'))
  assert.ok(policy.stable_signing.macos.includes('ad-hoc'))
  assert.ok(policy.stable_signing_global.includes('ad-hoc'))
})

test('Stable policy and contract exclude Windows even when an asset is marked signed', () => {
  const root = tempRoot()
  const manifestPath = completeCandidate(root, approvedPolicy(root), 'ad-hoc')
  const manifest = JSON.parse(readFileSync(manifestPath, 'utf8'))
  const policy = JSON.parse(readFileSync(join(REPO, 'release/policy.json'), 'utf8'))
  assert.deepEqual(policy.stable_required_platforms, ['server', 'macos', 'source'])
  assert.ok(!Object.hasOwn(policy.stable_signing, 'windows'))

  manifest.gates = Object.entries(policy.stable_required_gates).flatMap(([platform, gates]) =>
    gates.map((name) => ({ name: `${platform}:${name}`, status: 'passed', evidence: 'test fixture' })),
  )
  writeJson(manifestPath, manifest)
  run(['validate', '--manifest', manifestPath, '--mode', 'stable'])

  manifest.assets.push({
    ...manifest.assets.find((asset) => asset.platform === 'macos'),
    name: 'kshift-0.1.0-windows.exe',
    platform: 'windows',
    architecture: 'x86_64',
    signing_status: 'signed',
    sha256: 'f'.repeat(64),
  })
  writeJson(manifestPath, manifest)
  const result = run(['validate', '--manifest', manifestPath, '--mode', 'stable'], 2)
  assert.match(result.stderr, /manifest\.assets\[\d+\]\.platform is invalid/)
})

test('builds a contract-v1 fragment with byte count and SHA-256', () => {
  const root = tempRoot()
  fragment(root, 'macos', { role: 'application', signingStatus: 'signed' })
  const output = JSON.parse(readFileSync(join(root, 'macos.fragment.json'), 'utf8'))
  assert.equal(output.schema_version, '1')
  assert.equal(output.assets[0].size_bytes, 'fixture-macos'.length)
  assert.match(output.assets[0].sha256, /^[0-9a-f]{64}$/)
  assert.equal(output.provenance.run_attempt, 1)
})

test('merges and validates a fully gated stable release with approved policy', () => {
  const root = tempRoot()
  const policy = approvedPolicy(root)
  const manifestPath = completeCandidate(root, policy)
  const manifest = JSON.parse(readFileSync(manifestPath, 'utf8'))
  assert.equal(manifest.schema_version, '1')
  assert.equal(manifest.release_status, 'draft')
  assert.equal(manifest.signing.status, 'signed')
  run(['validate', '--manifest', manifestPath, '--mode', 'stable', '--policy', policy])
  const releaseAssets = flattenAssets(root, manifest)
  run(['verify-assets', '--manifest', manifestPath, '--assets-dir', releaseAssets])
  const tamperName = manifest.assets[0].name
  writeFileSync(join(releaseAssets, tamperName), 'tampered')
  const tampered = run(['verify-assets', '--manifest', manifestPath, '--assets-dir', releaseAssets], 2)
  assert.match(tampered.stderr, /size mismatch|sha256 mismatch/)
})

test('Promote aborts before writes if an asset and SHA256SUMS change but the verified manifest does not', () => {
  const root = tempRoot()
  const manifestPath = completeCandidate(root, approvedPolicy(root))
  const verifiedManifest = readFileSync(manifestPath)
  const verifiedDigest = createHash('sha256').update(verifiedManifest).digest('hex')
  const manifest = JSON.parse(verifiedManifest)
  const releaseAssets = flattenAssets(root, manifest)
  copyFileSync(manifestPath, join(releaseAssets, 'release-manifest.json'))
  const evidence = join(releaseAssets, 'release-evidence.json')
  run(['evidence', '--manifest', manifestPath, '--output', evidence])
  const originalEvidence = readFileSync(evidence)
  run(['verify-assets', '--manifest', manifestPath, '--assets-dir', releaseAssets])

  const asset = manifest.assets[0]
  // Same byte count: only the manifest digest can detect the substitution.
  const assetPath = join(releaseAssets, asset.name)
  const replacement = readFileSync(assetPath)
  replacement[0] ^= 0xff
  writeFileSync(assetPath, replacement)
  run(['checksums', '--dir', releaseAssets, '--output', join(releaseAssets, 'SHA256SUMS')])
  const checksumCheck = spawnSync('sha256sum', ['-c', 'SHA256SUMS'], { cwd: releaseAssets, encoding: 'utf8' })
  assert.equal(checksumCheck.status, 0, checksumCheck.stderr)

  // Execute the workflow's actual mutating step against a local fake Draft.
  const workflow = join(REPO, '.github/workflows/release-orchestrate.yml')
  const extracted = spawnSync('ruby', ['-ryaml', '-e',
    'steps = YAML.load_file(ARGV.fetch(0)).fetch("jobs").fetch("promote").fetch("steps"); ' +
    'print steps.find { |step| step["id"] == "mark-promoted" }.fetch("run")', workflow,
  ], { encoding: 'utf8' })
  assert.equal(extracted.status, 0, extracted.stderr)

  const bin = join(root, 'bin')
  mkdirSync(bin)
  const writeLog = join(root, 'remote-write')
  writeFileSync(join(bin, 'gh'), `#!/usr/bin/env bash
set -euo pipefail
case "$1 $2" in
  'release view') printf 'true\\n' ;;
  'release download') cp -R "$DRAFT_FIXTURE"/. "$7/" ;;
  'release upload'|'release edit') printf '%s\\n' "$*" >> "$WRITE_LOG"; exit 99 ;;
  *) exit 98 ;;
esac
`, { mode: 0o755 })
  const promote = spawnSync('bash', ['-c', extracted.stdout], {
    cwd: REPO,
    encoding: 'utf8',
    env: {
      ...process.env,
      PATH: `${bin}:${process.env.PATH}`,
      DRAFT_FIXTURE: releaseAssets,
      WRITE_LOG: writeLog,
      RUNNER_TEMP: root,
      GITHUB_REPOSITORY: 'wyz541/Kshift',
      GITHUB_ACTOR: 'fixture-actor',
      GITHUB_RUN_ID: '42',
      TAG: manifest.tag,
      VERIFIED_MANIFEST_SHA256: verifiedDigest,
    },
  })
  assert.equal(promote.status, 2, `${promote.stdout}\n${promote.stderr}`)
  assert.ok(promote.stderr.includes(`sha256 mismatch: ${asset.name}`), promote.stderr)
  assert.deepEqual(readFileSync(join(root, 'promote', 'release-manifest.json')), verifiedManifest)
  assert.deepEqual(readFileSync(join(root, 'promote', 'release-evidence.json')), originalEvidence)
  assert.equal(existsSync(writeLog), false)
})

test('stable merge rejects iOS assets when policy marks iOS internal-test only', () => {
  const root = tempRoot()
  const policy = approvedPolicy(root)
  const candidatePath = candidate(root, 'stable')
  writeJson(candidatePath, { ...JSON.parse(readFileSync(candidatePath, 'utf8')), required_platforms: ['server', 'macos', 'ios', 'source'] })
  fragment(root, 'server', { role: 'server-bundle', signingStatus: 'unsigned', assetSigningStatus: 'not-applicable', gates: ['build', 'health'] })
  fragment(root, 'macos', { role: 'application', signingStatus: 'signed', assetSigningStatus: 'signed', gates: ['build', 'signature'] })
  fragment(root, 'ios', { role: 'application', signingStatus: 'testflight', assetSigningStatus: 'testflight', gates: ['build', 'distribution-signature'] })
  fragment(root, 'source', { role: 'source', signingStatus: 'unsigned', assetSigningStatus: 'not-applicable', gates: ['source-archive'] })
  const sbom = join(root, 'sbom.spdx.json')
  writeFileSync(sbom, '{}')
  const result = run(['merge', '--candidate', candidatePath, '--fragments-dir', root, '--sbom', sbom, '--output', join(root, 'out.json'), '--mode', 'stable', '--policy', policy], 2)
  assert.match(result.stderr, /stable candidate contains non-required platform: ios/)
})

test('stable merge accepts an ad-hoc macOS release with policy approval', () => {
  const root = tempRoot()
  const policy = approvedPolicy(root)
  const manifestPath = completeCandidate(root, policy, 'ad-hoc')
  const manifest = JSON.parse(readFileSync(manifestPath, 'utf8'))
  assert.equal(manifest.signing.status, 'ad-hoc')
  assert.equal(manifest.signing.notarization, 'not-requested')
  assert.equal(manifest.assets.find((asset) => asset.platform === 'macos').signing_status, 'ad-hoc')
  run(['validate', '--manifest', manifestPath, '--mode', 'stable', '--policy', policy])
})

test('stable merge does not apply application signing policy to evidence assets', () => {
  const root = tempRoot()
  const policy = approvedPolicy(root)
  const manifestPath = completeCandidate(root, policy, 'ad-hoc', 0, {
    macosExtraAssets: [
      {
        name: 'kshift-0.1.0-macos-runtime-evidence.json',
        role: 'evidence',
        signingStatus: 'not-applicable',
      },
    ],
  })
  run(['validate', '--manifest', manifestPath, '--mode', 'stable', '--policy', policy])
})

test('stable merge rejects an unsigned macOS release', () => {
  const root = tempRoot()
  const policy = approvedPolicy(root)
  const result = completeCandidate(root, policy, 'unsigned', 2)
  assert.match(result.stderr, /stable signing status is not allowed for macos: unsigned/)
})

test('stable merge rejects a pending signing policy', () => {
  const root = tempRoot()
  const policy = approvedPolicy(root)
  writeJson(policy, { ...JSON.parse(readFileSync(policy, 'utf8')), decision_status: 'pending' })
  const candidatePath = candidate(root, 'stable')
  fragment(root, 'server', { role: 'server-bundle', signingStatus: 'unsigned', assetSigningStatus: 'not-applicable', gates: ['build', 'health'] })
  const sbom = join(root, 'sbom.spdx.json')
  writeFileSync(sbom, '{}')
  const result = run(['merge', '--candidate', candidatePath, '--fragments-dir', root, '--sbom', sbom, '--output', join(root, 'out.json'), '--mode', 'stable', '--policy', policy], 2)
  assert.match(result.stderr, /not approved/)
})

test('stable merge rejects mismatched source commits', () => {
  const root = tempRoot()
  const policy = approvedPolicy(root)
  const candidatePath = candidate(root, 'stable')
  fragment(root, 'server', {
    role: 'server-bundle',
    signingStatus: 'unsigned',
    assetSigningStatus: 'not-applicable',
    gates: ['build', 'health'],
    sourceCommit: 'c'.repeat(40),
  })
  const sbom = join(root, 'sbom.spdx.json')
  writeFileSync(sbom, '{}')
  const result = run(['merge', '--candidate', candidatePath, '--fragments-dir', root, '--sbom', sbom, '--output', join(root, 'out.json'), '--mode', 'stable', '--policy', policy], 2)
  assert.match(result.stderr, /source commit mismatch/)
})

test('fragment rejects path traversal in an asset name', () => {
  const root = tempRoot()
  const specPath = join(root, 'spec.json')
  writeJson(specPath, {
    schema_version: '1',
    product: 'Kshift',
    version: '0.1.0',
    channel: 'preview',
    source_commit: COMMIT,
    platform: 'macos',
    architecture: 'arm64',
    signing: { status: 'unsigned', identity: null, notarization: 'not-requested' },
    provenance: {
      workflow: 'release-platform-macos.yml',
      run_id: '1',
      run_attempt: 1,
      artifact_id: 'release-fragment-macos',
    },
    assets: [{ name: '../escape.dmg', platform: 'macos', architecture: 'arm64', role: 'application', signing_status: 'unsigned' }],
    gates: [{ name: 'build', status: 'passed', evidence: 'build log' }],
    limitations: [],
  })
  const result = run([
    'fragment',
    '--spec', specPath,
    '--assets-dir', root,
    '--output', join(root, 'fragment.json'),
  ], 2)
  assert.match(result.stderr, /safe release filename/)
})

test('draft merge records missing platforms without calling the release stable', () => {
  const root = tempRoot()
  const candidatePath = candidate(root, 'preview')
  fragment(root, 'server', {
    role: 'server-bundle',
    signingStatus: 'unsigned',
    assetSigningStatus: 'not-applicable',
    gates: ['build'],
    channel: 'preview',
  })
  const sbom = join(root, 'sbom.spdx.json')
  writeFileSync(sbom, '{}')
  const manifestPath = join(root, 'draft.json')
  run(['merge', '--candidate', candidatePath, '--fragments-dir', root, '--sbom', sbom, '--output', manifestPath, '--mode', 'draft'])
  const manifest = JSON.parse(readFileSync(manifestPath, 'utf8'))
  assert.equal(manifest.release_status, 'draft')
  assert.equal(manifest.missing_platforms.length, 2)
})

test('collects fragments and their referenced assets from downloaded artifacts', () => {
  const root = tempRoot()
  fragment(root, 'server', {
    role: 'server-bundle',
    signingStatus: 'unsigned',
    assetSigningStatus: 'not-applicable',
    gates: ['build'],
    channel: 'preview',
  })
  const output = join(root, 'collected')
  run(['collect', '--artifacts-dir', root, '--output-dir', output])
  assert.ok(readFileSync(join(output, 'server.fragment.json'), 'utf8').includes('server-bundle'))
  assert.ok(readFileSync(join(output, 'kshift-0.1.0-server.bin'), 'utf8').includes('fixture'))
})

test('generates a deterministic SPDX document from lockfiles', () => {
  const root = tempRoot()
  writeFileSync(join(root, 'Cargo.lock'), '[[package]]\nname = "kshift-server"\nversion = "0.1.0"\n')
  const output = join(root, 'sbom.spdx.json')
  const sbomResult = spawnSync(process.execPath, [
    join(REPO, 'release/tools/generate-sbom.mjs'),
    '--root', root,
    '--output', output,
    '--version', '0.1.0',
    '--source-commit', COMMIT,
  ], { encoding: 'utf8' })
  assert.equal(sbomResult.status, 0, sbomResult.stderr)
  const sbom = JSON.parse(readFileSync(output, 'utf8'))
  assert.equal(sbom.spdxVersion, 'SPDX-2.3')
  assert.equal(sbom.packages.length, 2)
  assert.equal(sbom.relationships.length, 2)
})

test('example candidate satisfies the candidate contract', () => {
  const result = run(['validate-candidate', '--candidate', 'release/examples/candidate.json'])
  assert.match(result.stdout, /"status":"passed"/)
})

test('computes a stable database migration context', () => {
  const root = tempRoot()
  const migrations = join(root, 'migrations')
  mkdirSync(migrations)
  writeFileSync(join(migrations, '0001_first.sql'), 'SELECT 1;\n')
  writeFileSync(join(migrations, '0002_second.sql'), 'SELECT 2;\n')
  const output = join(root, 'database.json')
  const result = spawnSync(process.execPath, [
    join(REPO, 'release/tools/compute-database-context.mjs'),
    '--migrations-dir', migrations,
    '--schema-version', '1',
    '--exact-version', '18.7',
    '--output', output,
  ], { encoding: 'utf8' })
  assert.equal(result.status, 0, result.stderr)
  const context = JSON.parse(readFileSync(output, 'utf8'))
  assert.equal(context.schema_version, '1')
  assert.match(context.migration_digest, /^[0-9a-f]{64}$/)
})

test('checksums are deterministic', () => {
  const root = tempRoot()
  const assets = join(root, 'assets')
  mkdirSync(assets)
  writeFileSync(join(assets, 'a.bin'), 'a')
  writeFileSync(join(assets, 'b.bin'), 'b')
  const sums = join(root, 'SHA256SUMS')
  run(['checksums', '--dir', assets, '--output', sums])
  const lines = readFileSync(sums, 'utf8').trim().split('\n')
  assert.deepEqual(lines.map((line) => line.slice(66)), ['a.bin', 'b.bin'])
})

function runtimeFixture(root) {
  const bundle = join(root, 'server-bundle')
  const candidateCommit = spawnSync('git', ['rev-parse', 'HEAD'], { cwd: REPO, encoding: 'utf8' }).stdout.trim()
  mkdirSync(join(bundle, 'bin'), { recursive: true })
  writeFileSync(join(bundle, 'bin/kshift-server'), 'server-binary')
  writeFileSync(join(bundle, 'bin/kshift-ops'), 'ops-binary')
  writeFileSync(join(bundle, 'BUILD_INFO.json'), `${JSON.stringify({
    product: 'Kshift',
    version: '0.1.0',
    channel: 'stable',
    source_commit: candidateCommit,
    built_at: 'ignored',
  })}\n`)
  const source = JSON.parse(runRuntimeEvidence(['source-digest', '--root', REPO, '--platform', 'server']).stdout)
  const bundleDigest = JSON.parse(runRuntimeEvidence([
    'tree-digest', '--root', bundle, '--exclude', 'BUILD_INFO.json',
  ]).stdout).sha256
  const digest = (value) => createHash('sha256').update(value).digest('hex')
  const evidence = {
    schema_version: '1',
    kind: 'runtime-release-evidence',
    product: 'Kshift',
    version: '0.1.0',
    channel: 'stable',
    platform: 'server',
    generated_at: new Date().toISOString(),
    source: {
      commit: candidateCommit,
      tree_state: 'clean',
      input_algorithm: source.algorithm,
      input_scope: source.scope,
      input_sha256: source.sha256,
    },
    host: { os: 'macOS', architecture: 'arm64', os_version: '27.0.1' },
    artifact: {
      server_sha256: digest('server-binary'),
      ops_sha256: digest('ops-binary'),
      bundle_payload_sha256: bundleDigest,
    },
    gates: [
      {
        name: 'health',
        status: 'passed',
        detail: { before: 'SERVING', after: 'SERVING' },
      },
    ],
    limitations: [],
  }
  const evidencePath = join(root, 'server-runtime.json')
  writeJson(evidencePath, evidence)
  return { bundle, evidence, evidencePath, candidateCommit }
}

test('runtime evidence binds source inputs and server artifact digests', () => {
  const root = tempRoot()
  const fixture = runtimeFixture(root)
  const output = join(root, 'server-gates.json')
  runRuntimeEvidence([
    'verify',
    '--root', REPO,
    '--evidence', fixture.evidencePath,
    '--platform', 'server',
    '--version', '0.1.0',
    '--channel', 'stable',
    '--candidate-commit', fixture.candidateCommit,
    '--bundle', fixture.bundle,
    '--expected-gates', 'health',
    '--output', output,
  ])
  const gates = JSON.parse(readFileSync(output, 'utf8'))
  assert.equal(gates.status, 'passed')
  assert.deepEqual(gates.gates.map((gate) => gate.name), ['health'])
})

test('runtime evidence fails closed when source inputs changed', () => {
  const root = tempRoot()
  const fixture = runtimeFixture(root)
  fixture.evidence.source.input_sha256 = 'c'.repeat(64)
  writeJson(fixture.evidencePath, fixture.evidence)
  const result = runRuntimeEvidence([
    'verify',
    '--root', REPO,
    '--evidence', fixture.evidencePath,
    '--platform', 'server',
    '--version', '0.1.0',
    '--channel', 'stable',
    '--candidate-commit', fixture.candidateCommit,
    '--bundle', fixture.bundle,
    '--expected-gates', 'health',
    '--output', join(root, 'server-gates.json'),
  ], 2)
  assert.match(result.stderr, /source inputs do not match/)
})

test('portable runtime evidence accepts a rebuild with matching source and build identity', () => {
  const root = tempRoot()
  const fixture = runtimeFixture(root)
  writeFileSync(join(fixture.bundle, 'bin/kshift-server'), 'rebuilt-server-binary')
  const output = join(root, 'server-gates.json')
  runRuntimeEvidence([
    'verify',
    '--root', REPO,
    '--evidence', fixture.evidencePath,
    '--platform', 'server',
    '--version', '0.1.0',
    '--channel', 'stable',
    '--candidate-commit', fixture.candidateCommit,
    '--bundle', fixture.bundle,
    '--artifact-mode', 'portable',
    '--expected-gates', 'health',
    '--output', output,
  ])
  const result = JSON.parse(readFileSync(output, 'utf8'))
  assert.equal(result.artifact_mode, 'portable')
})

test('runtime evidence rejects incomplete gate detail', () => {
  const root = tempRoot()
  const fixture = runtimeFixture(root)
  fixture.evidence.gates[0].detail.after = 'NOT_SERVING'
  writeJson(fixture.evidencePath, fixture.evidence)
  const result = runRuntimeEvidence([
    'verify',
    '--root', REPO,
    '--evidence', fixture.evidencePath,
    '--platform', 'server',
    '--version', '0.1.0',
    '--channel', 'stable',
    '--candidate-commit', fixture.candidateCommit,
    '--bundle', fixture.bundle,
    '--expected-gates', 'health',
    '--output', join(root, 'server-gates.json'),
  ], 2)
  assert.match(result.stderr, /SERVING before and after restart/)
})
