import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { copyFileSync, cpSync, existsSync, mkdirSync, readdirSync, readFileSync, statSync, unlinkSync, writeFileSync } from 'node:fs'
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

test('Promote binds the complete attached Draft to the approval-time inventory', async (t) => {
  const root = tempRoot()
  const manifestPath = completeCandidate(root, approvedPolicy(root))
  const verifiedManifest = readFileSync(manifestPath)
  const verifiedDigest = createHash('sha256').update(verifiedManifest).digest('hex')
  const manifest = JSON.parse(verifiedManifest)
  const releaseAssets = flattenAssets(root, manifest)
  copyFileSync(manifestPath, join(releaseAssets, 'release-manifest.json'))
  const evidenceName = 'release-evidence.json'
  const fragmentName = 'server.fragment.json'
  run(['evidence', '--manifest', manifestPath, '--output', join(releaseAssets, evidenceName)])
  copyFileSync(join(root, fragmentName), join(releaseAssets, fragmentName))
  assert.ok(!manifest.assets.some(({ name }) => [evidenceName, fragmentName, 'SHA256SUMS'].includes(name)))

  function checksums(directory) {
    run(['checksums', '--dir', directory, '--output', join(directory, 'SHA256SUMS')])
    const check = spawnSync('sha256sum', ['-c', 'SHA256SUMS'], { cwd: directory, encoding: 'utf8' })
    assert.equal(check.status, 0, check.stderr)
  }
  function listing(directory, output) {
    writeJson(output, {
      id: 'RE_test',
      isDraft: true,
      assets: readdirSync(directory).map((name) => {
        const bytes = readFileSync(join(directory, name))
        return {
          name, id: `RA_${name}`, size: bytes.length, state: 'uploaded',
          digest: `sha256:${createHash('sha256').update(bytes).digest('hex')}`,
        }
      }),
    })
  }
  function substitute(directory, name) {
    const file = join(directory, name)
    const bytes = readFileSync(file)
    bytes[0] ^= 0xff // Same length; a size-only comparison would pass.
    writeFileSync(file, bytes)
  }

  checksums(releaseAssets)
  const workflow = join(REPO, '.github/workflows/release-orchestrate.yml')
  function workflowStep(job, id) {
    const extracted = spawnSync('ruby', ['-ryaml', '-e',
      'path, job, id = ARGV; steps = YAML.load_file(path).fetch("jobs").fetch(job).fetch("steps"); ' +
      'print steps.find { |step| step["id"] == id }.fetch("run")', workflow, job, id,
    ], { encoding: 'utf8' })
    assert.equal(extracted.status, 0, extracted.stderr)
    return extracted.stdout
  }

  const bin = join(root, 'bin')
  const inventory = join(root, 'verified-draft-attachments.json')
  mkdirSync(bin)
  writeFileSync(join(bin, 'gh'), `#!/usr/bin/env bash
set -euo pipefail
case "$1 $2" in
  'release view') cat "$DRAFT_LISTING" ;;
  'release download') test "$6" = --dir; cp -R "$DRAFT_FIXTURE"/. "$7/" ;;
  'run download')
    test "$3" = "$GITHUB_RUN_ID"
    test "$6 $7 $8" = '--name verified-draft-attachments-2 --dir'
    cp "$APPROVAL_FIXTURE" "$9/verified-draft-attachments.json" ;;
  'release upload'|'release edit') printf '%s\\n' "$*" >> "$WRITE_LOG"; exit 99 ;;
  *) exit 98 ;;
esac
`, { mode: 0o755 })
  const commonEnv = {
    ...process.env,
    PATH: `${bin}:${process.env.PATH}`,
    APPROVAL_FIXTURE: inventory,
    GITHUB_REPOSITORY: 'Nea541/Kshift',
    GITHUB_ACTOR: 'fixture-actor',
    GITHUB_RUN_ID: '42',
    GITHUB_RUN_ATTEMPT: '2',
    TAG: manifest.tag,
    VERIFIED_MANIFEST_SHA256: verifiedDigest,
  }
  const verificationListing = join(root, 'listing-before.json')
  const verificationOutput = join(root, 'github-output')
  listing(releaseAssets, verificationListing)
  cpSync(releaseAssets, join(root, 'verify'), { recursive: true })
  const pin = spawnSync('bash', ['-c', workflowStep('verify-draft', 'pin-attachments')], {
    cwd: REPO, encoding: 'utf8',
    env: { ...commonEnv, RUNNER_TEMP: root, DRAFT_LISTING: verificationListing, GITHUB_OUTPUT: verificationOutput },
  })
  assert.equal(pin.status, 0, `${pin.stdout}\n${pin.stderr}`)
  const outputs = Object.fromEntries(readFileSync(verificationOutput, 'utf8').trim().split('\n').map((line) => line.split('=')))
  const pinned = JSON.parse(readFileSync(inventory))
  assert.deepEqual(pinned.assets.map(({ name }) => name), readdirSync(releaseAssets).sort())
  assert.ok([evidenceName, fragmentName, 'release-manifest.json', 'SHA256SUMS'].every((name) =>
    pinned.assets.some((asset) => asset.name === name && Number.isInteger(asset.size_bytes) && /^[0-9a-f]{64}$/.test(asset.sha256))))
  assert.equal(outputs.artifact, 'verified-draft-attachments-2')
  const script = workflowStep('promote', 'mark-promoted')
  const invalidInventory = join(root, 'invalid-approval.json')
  writeJson(invalidInventory, { ...pinned, release_id: 'RE_other' })

  await t.test('approval inventory itself changed', () => {
    const attempt = tempRoot()
    const writeLog = join(attempt, 'remote-write')
    const promote = spawnSync('bash', ['-c', script], {
      cwd: REPO, encoding: 'utf8',
      env: {
        ...commonEnv, APPROVAL_FIXTURE: invalidInventory, WRITE_LOG: writeLog, RUNNER_TEMP: attempt,
        VERIFIED_INVENTORY_ARTIFACT: outputs.artifact, VERIFIED_INVENTORY_SHA256: outputs.sha256,
      },
    })
    assert.equal(promote.status, 1, `${promote.stdout}\n${promote.stderr}`)
    assert.equal(existsSync(join(attempt, 'promote')), false, 'do not download the Draft before validating the approval artifact')
    assert.equal(existsSync(writeLog), false)
  })

  const cases = [
    ['unchanged', () => {}, null],
    ['manifest-listed asset', (dir) => substitute(dir, manifest.assets[0].name), /sha256 mismatch:/],
    ['release-evidence', (dir) => substitute(dir, evidenceName), /changed \[SHA256SUMS, release-evidence\.json\]/],
    ['fragment', (dir) => substitute(dir, fragmentName), /changed \[SHA256SUMS, server\.fragment\.json\]/],
    ['extra attachment', (dir) => writeFileSync(join(dir, 'extra.json'), '{}'), /added \[extra\.json\]/],
    ['missing attachment', (dir) => unlinkSync(join(dir, fragmentName)), /missing \[server\.fragment\.json\]/],
    ['incomplete download', (dir) => unlinkSync(join(dir, fragmentName)), /missing downloaded Draft attachment: server\.fragment\.json/],
  ]
  for (const [label, change, error] of cases) {
    await t.test(label, () => {
      const attempt = tempRoot()
      const fixture = join(attempt, 'downloads')
      const draftListing = join(attempt, 'listing.json')
      const writeLog = join(attempt, 'remote-write')
      cpSync(releaseAssets, fixture, { recursive: true })
      change(fixture)
      const incomplete = label === 'incomplete download'
      if (!incomplete) checksums(fixture) // A consistent new checksum file is not approval evidence.
      listing(incomplete ? releaseAssets : fixture, draftListing)
      const originalEvidence = readFileSync(join(fixture, evidenceName))
      const promote = spawnSync('bash', ['-c', script], {
        cwd: REPO, encoding: 'utf8',
        env: {
          ...commonEnv,
          DRAFT_FIXTURE: fixture,
          DRAFT_LISTING: draftListing,
          WRITE_LOG: writeLog,
          RUNNER_TEMP: attempt,
          VERIFIED_INVENTORY_ARTIFACT: outputs.artifact,
          VERIFIED_INVENTORY_SHA256: outputs.sha256,
        },
      })
      const log = `${promote.stdout}\n${promote.stderr}`
      if (error) {
        assert.equal(promote.status, 2, log)
        assert.match(promote.stderr, error)
        assert.deepEqual(readFileSync(join(attempt, 'promote', 'release-manifest.json')), verifiedManifest)
        assert.deepEqual(readFileSync(join(attempt, 'promote', evidenceName)), originalEvidence)
        assert.equal(existsSync(writeLog), false)
      } else {
        assert.equal(promote.status, 99, log) // The mock stops the first GitHub write.
        assert.match(readFileSync(writeLog, 'utf8'), /^release upload /)
      }
    })
  }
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

test('macOS release build overlaps Rust FFI compilation and propagates both failures', () => {
  const root = tempRoot()
  mkdirSync(join(root, 'release/platform'), { recursive: true })
  mkdirSync(join(root, 'scripts'), { recursive: true })
  mkdirSync(join(root, 'bin'), { recursive: true })
  mkdirSync(join(root, 'Kshift.xcodeproj'), { recursive: true })
  copyFileSync(join(REPO, 'release/platform/build-macos.sh'), join(root, 'release/platform/build-macos.sh'))

  const ffiStarted = join(root, 'ffi.started')
  const ffiFinished = join(root, 'ffi.finished')
  writeFileSync(
    join(root, 'scripts/build-ffi.sh'),
    `#!/usr/bin/env zsh
set -euo pipefail
if [[ -n "\${KSHIFT_FFI_PREBUILD_STATUS_FILE:-}" ]]; then
  echo 'background FFI build must not receive prebuilt status env' >&2
  exit 11
fi
printf started > "$STUB_FFI_STARTED"
if [[ "\${STUB_FFI_FAIL:-0}" == "1" ]]; then
  exit 7
fi
sleep 0.4
printf finished > "$STUB_FFI_FINISHED"
`,
    { mode: 0o755 },
  )
  writeFileSync(
    join(root, 'bin/xcodebuild'),
    `#!/usr/bin/env zsh
set -euo pipefail
test -n "$KSHIFT_FFI_PREBUILD_STATUS_FILE"
test -n "$KSHIFT_FFI_PREBUILD_PID"
for attempt in {1..40}; do
  [[ -f "$STUB_FFI_STARTED" ]] && break
  sleep 0.05
done
test -f "$STUB_FFI_STARTED"
test ! -f "$STUB_FFI_FINISHED"
if [[ "\${STUB_XCODEBUILD_FAIL:-0}" == "1" ]]; then
  exit 9
fi
derived_data=""
cache_enabled=0
cas_path=""
while [[ $# -gt 0 ]]; do
  if [[ "$1" == "-derivedDataPath" ]]; then
    derived_data="$2"
    shift 2
    continue
  fi
  if [[ "$1" == "COMPILATION_CACHE_ENABLE_CACHING=YES" ]]; then
    cache_enabled=1
  fi
  if [[ "$1" == COMPILATION_CACHE_CAS_PATH=* ]]; then
    cas_path="\${1#*=}"
  fi
  shift
done
test "$cache_enabled" = 1
test -n "$cas_path"
test -d "$cas_path"
mkdir -p "$derived_data/Build/Products/Release/Kshift-macOS.app/Contents/MacOS"
`,
    { mode: 0o755 },
  )
  for (const command of ['codesign', 'ditto', 'shasum']) {
    writeFileSync(join(root, 'bin', command), '#!/usr/bin/env zsh\nexit 0\n', { mode: 0o755 })
  }

  writeFileSync(
    join(root, 'bin/hdiutil'),
    `#!/usr/bin/env zsh
set -eu
if [[ "$1" == verify ]]; then
  grep -qx complete "$2"
  exit
fi
test "$1" = create
echo create >> "$KSHIFT_OUTPUT_DIR/attempts"
if [[ -e "$argv[-1]" ]]; then exit 23; fi
echo partial > "$argv[-1]"
if [[ -f "$STUB_ALWAYS_FAIL" || $(wc -l < "$KSHIFT_OUTPUT_DIR/attempts") -eq 1 ]]; then exit 17; fi
echo complete > "$argv[-1]"
`,
    { mode: 0o755 },
  )

  const attempts = join(root, 'dist/attempts')
  const dmg = join(root, 'dist/kshift-0.1.0-macos-arm64.dmg')
  const alwaysFail = join(root, 'fail-dmg')
  const env = {
    STUB_ALWAYS_FAIL: alwaysFail,
    ...process.env,
    PATH: `${join(root, 'bin')}:${process.env.PATH}`,
    KSHIFT_VERSION: '0.1.0',
    KSHIFT_CHANNEL: 'preview',
    KSHIFT_RUST_PROFILE: 'release',
    KSHIFT_OUTPUT_DIR: join(root, 'dist'),
    KSHIFT_MACOS_DERIVED_DATA: join(root, 'derived'),
    STUB_FFI_STARTED: ffiStarted,
    STUB_FFI_FINISHED: ffiFinished,
  }
  let result = spawnSync('zsh', [join(root, 'release/platform/build-macos.sh')], { cwd: root, env, encoding: 'utf8' })
  assert.equal(result.status, 0, `unexpected exit ${result.status}\nstdout=${result.stdout}\nstderr=${result.stderr}`)
  assert.equal(readFileSync(ffiStarted, 'utf8'), 'started')
  assert.equal(readFileSync(ffiFinished, 'utf8'), 'finished')

  assert.equal(readFileSync(attempts, 'utf8').trim().split('\n').length, 2)
  assert.equal(readFileSync(dmg, 'utf8').trim(), 'complete')

  unlinkSync(dmg)
  unlinkSync(attempts)
  unlinkSync(ffiStarted)
  unlinkSync(ffiFinished)
  writeFileSync(alwaysFail, '')
  result = spawnSync('zsh', [join(root, 'release/platform/build-macos.sh')], { cwd: root, env, encoding: 'utf8' })
  assert.equal(result.status, 17)
  assert.equal(readFileSync(attempts, 'utf8').trim().split('\n').length, 3)
  assert.equal(existsSync(dmg), false)
  assert.deepEqual(readdirSync(env.KSHIFT_MACOS_DERIVED_DATA).filter(name => name.endsWith('.dmg')), [])

  unlinkSync(alwaysFail)
  unlinkSync(ffiStarted)
  unlinkSync(ffiFinished)
  result = spawnSync('zsh', [join(root, 'release/platform/build-macos.sh')], {
    cwd: root,
    env: { ...env, STUB_FFI_FAIL: '1' },
    encoding: 'utf8',
  })
  assert.notEqual(result.status, 0)
  assert.match(result.stderr, /Rust FFI build failed/)

  unlinkSync(ffiStarted)
  if (existsSync(ffiFinished)) unlinkSync(ffiFinished)
  result = spawnSync('zsh', [join(root, 'release/platform/build-macos.sh')], {
    cwd: root,
    env: { ...env, STUB_XCODEBUILD_FAIL: '1' },
    encoding: 'utf8',
  })
  assert.equal(result.status, 9)
})

test('build-ffi consumes the prebuilt status handshake without rebuilding', () => {
  const root = tempRoot()
  mkdirSync(join(root, 'scripts'), { recursive: true })
  mkdirSync(join(root, '.build/ffi/macos'), { recursive: true })
  copyFileSync(join(REPO, 'scripts/build-ffi.sh'), join(root, 'scripts/build-ffi.sh'))
  writeFileSync(
    join(root, 'scripts/rust-toolchain.sh'),
    '#!/bin/zsh\necho "cargo should not run for a prebuilt FFI" >&2\nexit 99\n',
    { mode: 0o755 },
  )
  const artifact = join(root, '.build/ffi/macos/libkshift_ffi.a')
  const status = join(root, 'ffi.status')
  writeFileSync(artifact, 'prebuilt-ffi')
  writeFileSync(status, '0\n')

  const env = {
    ...process.env,
    KSHIFT_FFI_PREBUILD_STATUS_FILE: status,
  }
  let result = spawnSync('zsh', [join(root, 'scripts/build-ffi.sh'), 'macos'], { cwd: root, env, encoding: 'utf8' })
  assert.equal(result.status, 0, result.stderr)
  assert.match(result.stdout, /Using prebuilt Rust FFI/)

  writeFileSync(status, '7\n')
  result = spawnSync('zsh', [join(root, 'scripts/build-ffi.sh'), 'macos'], { cwd: root, env, encoding: 'utf8' })
  assert.notEqual(result.status, 0)
  assert.match(result.stderr, /prebuilt Rust FFI failed with status 7/)

  writeFileSync(status, '0\n')
  unlinkSync(artifact)
  result = spawnSync('zsh', [join(root, 'scripts/build-ffi.sh'), 'macos'], { cwd: root, env, encoding: 'utf8' })
  assert.notEqual(result.status, 0)
  assert.match(result.stderr, /prebuilt Rust FFI artifact is missing/)

  writeFileSync(artifact, 'prebuilt-ffi')
  unlinkSync(status)
  const startedAt = Date.now()
  result = spawnSync(
    'zsh',
    ['-c', '(sleep 0.25; printf "0\\n" > "$KSHIFT_FFI_PREBUILD_STATUS_FILE") & zsh "$1" macos', 'wait-test', join(root, 'scripts/build-ffi.sh')],
    { cwd: root, env, encoding: 'utf8' },
  )
  assert.equal(result.status, 0, result.stderr)
  assert.match(result.stdout, /Using prebuilt Rust FFI/)
  assert.ok(Date.now() - startedAt >= 200, 'prebuild handshake did not wait for the background status')
})

test('iOS preview build overlaps Rust FFI and passes compilation cache settings', () => {
  const root = tempRoot()
  mkdirSync(join(root, 'release/platform'), { recursive: true })
  mkdirSync(join(root, 'scripts'), { recursive: true })
  mkdirSync(join(root, 'bin'), { recursive: true })
  mkdirSync(join(root, 'Kshift.xcodeproj'), { recursive: true })
  copyFileSync(join(REPO, 'release/platform/build-ios.sh'), join(root, 'release/platform/build-ios.sh'))

  const ffiStarted = join(root, 'ffi.started')
  const ffiFinished = join(root, 'ffi.finished')
  writeFileSync(
    join(root, 'scripts/build-ffi.sh'),
    `#!/usr/bin/env zsh
set -euo pipefail
if [[ -n "\${KSHIFT_FFI_PREBUILD_STATUS_FILE:-}" ]]; then
  echo 'background FFI build must not receive prebuilt status env' >&2
  exit 11
fi
printf started > "$STUB_FFI_STARTED"
if [[ "\${STUB_FFI_FAIL:-0}" == "1" ]]; then
  exit 7
fi
sleep 0.25
printf finished > "$STUB_FFI_FINISHED"
`,
    { mode: 0o755 },
  )
  writeFileSync(
    join(root, 'bin/xcodebuild'),
    `#!/usr/bin/env zsh
set -euo pipefail
test -n "$KSHIFT_FFI_PREBUILD_STATUS_FILE"
test -n "$KSHIFT_FFI_PREBUILD_PID"
for attempt in {1..40}; do
  [[ -f "$STUB_FFI_STARTED" ]] && break
  sleep 0.05
done
test -f "$STUB_FFI_STARTED"
test ! -f "$STUB_FFI_FINISHED"
derived_data=""
cache_enabled=0
cas_path=""
deployment_target=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -derivedDataPath) derived_data="$2"; shift 2; continue ;;
    COMPILATION_CACHE_ENABLE_CACHING=YES) cache_enabled=1 ;;
    COMPILATION_CACHE_CAS_PATH=*) cas_path="\${1#*=}" ;;
    IPHONEOS_DEPLOYMENT_TARGET=*) deployment_target="\${1#*=}" ;;
  esac
  shift
done
test "$cache_enabled" = 1
test -n "$cas_path"
test -d "$cas_path"
test "$deployment_target" = 26.0
mkdir -p "$derived_data/Build/Products/Release-iphoneos/Kshift-iOS.app/Contents/MacOS"
`,
    { mode: 0o755 },
  )
  for (const command of ['zip', 'unzip', 'shasum']) {
    writeFileSync(join(root, 'bin', command), '#!/usr/bin/env zsh\nexit 0\n', { mode: 0o755 })
  }

  const env = {
    ...process.env,
    PATH: `${join(root, 'bin')}:${process.env.PATH}`,
    TMPDIR: root,
    KSHIFT_VERSION: '0.1.0',
    KSHIFT_CHANNEL: 'preview',
    KSHIFT_RUST_PROFILE: 'release',
    KSHIFT_OUTPUT_DIR: join(root, 'dist'),
    KSHIFT_IOS_DERIVED_DATA: join(root, 'ios-derived'),
    KSHIFT_IOS_CAS_PATH: join(root, 'ios-cas'),
    STUB_FFI_STARTED: ffiStarted,
    STUB_FFI_FINISHED: ffiFinished,
  }
  let result = spawnSync('zsh', [join(root, 'release/platform/build-ios.sh')], { cwd: root, env, encoding: 'utf8' })
  assert.equal(result.status, 0, `unexpected exit ${result.status}\nstdout=${result.stdout}\nstderr=${result.stderr}`)
  assert.equal(readFileSync(ffiStarted, 'utf8'), 'started')
  assert.equal(readFileSync(ffiFinished, 'utf8'), 'finished')

  unlinkSync(ffiStarted)
  unlinkSync(ffiFinished)
  result = spawnSync('zsh', [join(root, 'release/platform/build-ios.sh')], {
    cwd: root,
    env: { ...env, STUB_FFI_FAIL: '1' },
    encoding: 'utf8',
  })
  assert.notEqual(result.status, 0)
  assert.match(result.stderr, /Rust FFI build failed/)
})

test('release workflows cache build inputs while preserving release gates', () => {
  const macos = readFileSync(join(REPO, '.github/workflows/release-platform-macos.yml'), 'utf8')
  const server = readFileSync(join(REPO, '.github/workflows/release-platform-server.yml'), 'utf8')
  const ios = readFileSync(join(REPO, '.github/workflows/release-platform-ios.yml'), 'utf8')
  const orchestrator = readFileSync(join(REPO, '.github/workflows/release-orchestrate.yml'), 'utf8')
  const cachePin = /actions\/cache@[0-9a-f]{40}/

  assert.match(macos, cachePin)
  assert.match(server, cachePin)
  assert.match(ios, cachePin)
  assert.doesNotMatch(macos, /brew install xcodegen/)
  assert.doesNotMatch(ios, /brew install xcodegen/)
  assert.match(macos, /cargo-ffi-release-v3-/)
  assert.match(macos, /MACOSX_DEPLOYMENT_TARGET: "26\.0"/)
  assert.match(macos, /KSHIFT_MACOS_DERIVED_DATA:/)
  assert.match(macos, /build\/macos-release/)
  assert.match(macos, /KSHIFT_MACOS_CAS_PATH:/)
  assert.match(macos, /build\/xcode-compilation-cache/)
  assert.match(macos, /xcode-macos-cas-v1-/)
  assert.match(macos, /Read Xcode version/)
  assert.match(macos, /Verify macOS runtime evidence/)
  assert.match(macos, /Attest macOS artifacts/)
  assert.match(macos, /Upload macOS fragment/)

  assert.match(server, /cargo-server-release-v3-/)
  assert.match(server, /target\/aarch64-apple-darwin\/release/)
  assert.match(server, /hashFiles\('Cargo\.lock', 'Cargo\.toml', 'crates\/\*\*\/Cargo\.toml', 'rust-toolchain\.toml'\)/)
  assert.match(server, /Verify server runtime evidence/)
  assert.match(server, /Attest server artifact/)
  assert.match(server, /Upload server fragment/)

  assert.match(ios, /targets: aarch64-apple-ios\n/)
  assert.doesNotMatch(ios, /aarch64-apple-ios-sim/)
  assert.match(ios, /cargo-ios-release-v3-/)
  assert.match(ios, /KSHIFT_IOS_DERIVED_DATA:/)
  assert.match(ios, /build\/ios-release/)
  assert.match(ios, /KSHIFT_IOS_CAS_PATH:/)
  assert.match(ios, /build\/xcode-ios-compilation-cache/)
  assert.match(ios, /xcode-ios-cas-v1-/)
  assert.match(ios, /Read Xcode version/)

  const macosScript = readFileSync(join(REPO, 'release/platform/build-macos.sh'), 'utf8')
  const iosScript = readFileSync(join(REPO, 'release/platform/build-ios.sh'), 'utf8')
  assert.match(macosScript, /COMPILATION_CACHE_ENABLE_CACHING=YES/)
  assert.match(iosScript, /COMPILATION_CACHE_ENABLE_CACHING=YES/)
  assert.match(macosScript, /KSHIFT_MACOS_PARALLEL_FFI/)
  assert.match(iosScript, /KSHIFT_IOS_PARALLEL_FFI/)

  for (const workflow of [macos, server, ios]) {
    assert.match(workflow, /~\/\.cargo\/registry\/index/)
    assert.match(workflow, /~\/\.cargo\/registry\/cache/)
    assert.match(workflow, /target\/(?:aarch64-apple-darwin|aarch64-apple-ios)\/release\n\s+target\/release\n\s+~\/\.cargo\/registry\/index/)
    assert.doesNotMatch(workflow, /\.cargo\/registry\/src/)
    for (const match of workflow.matchAll(/path:\s*\|\n((?:\s{12}.+\n)+)/g)) {
      const cachedPaths = match[1]
      assert.doesNotMatch(cachedPaths, /(?:^|\s)dist(?:\/|\s|$)/)
      assert.doesNotMatch(cachedPaths, /release\/evidence/)
      assert.doesNotMatch(cachedPaths, /release-manifest/)
    }
  }

  assert.match(orchestrator, /verify-draft:/)
  assert.match(orchestrator, /promote:/)
  assert.match(orchestrator, /name: promote-same-draft/)
  assert.match(orchestrator, /sha256sum -c SHA256SUMS/)
})
