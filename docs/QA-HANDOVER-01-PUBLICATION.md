# QA-HANDOVER-01 GitHub publication plan

Proposed ref is `qa/synthetic-handover` on the repository below. Use one new root commit from an independently reviewed snapshot. Local history includes 57 previously tracked paths under backend `target/` plus machine-specific documentation. A branch cut from the development tip would preserve that ancestry. The repository owner should review retention of the existing GitHub refs separately if access to their history is a concern. The authenticated GitHub visibility and remote branch list still need confirmation.

[ETF Loans GitHub repository](https://github.com/mohan2901-05/ETF---login)

## Files for review

- Include both applications, assets, build manifests and lockfiles, first-party tests, all checked-in migration source, the independent provider implementations, setup and operator scripts, and the standalone testing guide. V10 and V11 are source files and are outside the V1–V9 initialization path.
- Include the master tracker and shareable documentation after reviewing machine-specific historical entries. The known matches are in `AGENTS.md`, `FINAL_REPORT.md`, `docs/BE-06-ACCEPTANCE.md`, `docs/DEVELOPMENT-SETUP.md`, `docs/ETF_Loans_Master_Plan.md`, `docs/IMPLEMENTATION-STATUS.md` and `docs/LOCAL-DEVELOPMENT-WINDOWS.md`. Replace developer paths, temporary paths and device identifiers in the publication copy with relative paths or placeholders. Review workflows, deployment files and connection settings as source before including them.
- Exclude Git metadata, local agent settings, editor configuration, ignored reference captures, all `.local-dev` contents, real provider and Firebase configuration, DPAPI files, secrets and environment overrides, actual borrower data, database dumps, signing keys, and build outputs and caches. The local tracked history audit found generated output and personal paths. Filename and redacted content-signature checks found no confirmed provider secrets, private keys or borrower dumps. If a credential or dump is found in any ref, suspend publication and remediate the exposure before granting access. Rotate or revoke exposed credentials and coordinate any history remediation with the repository owner.

## Prepare and approve a candidate

The prepared local candidate is `.local-dev/qa-handover-publication` in the source workspace. The manifest at `.local-dev/qa-handover-publication-files.txt` lists its 344 files. From the original repository root, use that candidate path for approval and publication. The commands below regenerate the file selection if the candidate must be refreshed. Reapply the historical documentation redactions to any replacement candidate and review the exact files before publication.

```powershell
$snapshot = Join-Path (Get-Location) ('.local-dev/publication-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $snapshot | Out-Null
$ignoredTracked = @(git ls-files -ci --exclude-standard)
$publishable = git -c core.quotepath=false ls-files --cached --others --exclude-standard |
    Sort-Object -Unique |
    Where-Object { $_ -notin $ignoredTracked -and $_ -ne 'opencode.json' -and $_ -notmatch '^\.(vscode|idea|agents|agent|codex|aws|local-dev)/' }
foreach ($path in $publishable) {
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        $destination = Join-Path $snapshot $path
        New-Item -ItemType Directory -Path (Split-Path -Parent $destination) -Force | Out-Null
        Copy-Item -LiteralPath $path -Destination $destination
    }
}
```

## After explicit publication approval

Use authenticated `gh` and check that visibility is `PRIVATE`. Confirm the target ref is absent. Aravind needs a GitHub account and accepted read access to the private repository. Private repository access may include other published refs, so review their audience and retention before inviting him.

```powershell
$snapshot = Join-Path (Get-Location) '.local-dev/qa-handover-publication'
$repo = 'mohan2901-05/ETF---login'
$remote = "https://github.com/$repo.git"
$visibility = gh repo view $repo --json visibility --jq '.visibility'
if ($LASTEXITCODE -ne 0 -or $visibility -cne 'PRIVATE') { throw 'Confirm the repository is private first.' }
$existingRef = git ls-remote --heads $remote refs/heads/qa/synthetic-handover
if ($LASTEXITCODE -ne 0 -or $existingRef) { throw 'Cannot verify that the handover ref is available.' }

git -C $snapshot init --initial-branch=qa/synthetic-handover
git -C $snapshot add -- .
git -C $snapshot diff --cached --check
git -C $snapshot diff --cached --name-status
git -C $snapshot diff --cached --stat
```

Review the staged manifest and run the organization’s credential scanner against the exact staged files before creating the commit. Keep scanner output redacted. Confirm the workflow and deployment files cannot publish, deploy or contact providers from the handover ref when the branch is pushed.

```powershell
git -C $snapshot commit -m "Prepare synthetic ETF Loans borrower QA handover"
git -C $snapshot remote add origin $remote
git -C $snapshot push -u origin qa/synthetic-handover
```

Aravind’s exact clone and startup commands are in the [local testing guide](ETF_Loans_Local_Testing_Guide.md).
