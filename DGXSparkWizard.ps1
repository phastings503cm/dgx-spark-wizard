# DGXSparkWizard.ps1 - provision a fresh DGX Spark (ASUS Ascent GX10 or
# NVIDIA model) into a working private-AI box, end to end, from Windows.
#
# What it sets up on the Spark, over SSH:
#   - health check (GB10 GPU, docker, disk)
#   - Node.js + OpenClaw (native install, no sandbox)
#   - the 4-bit Qwen3.8-27B model (vLLM, correct SM121 flags)
#   - OpenClaw onboarding, wired to the local model, gateway as a service
#   - device approval for your browser
#
# You only do ONE thing on the Spark itself first (with a monitor):
# enable SSH. The wizard shows those three commands on screen.
#
# Run:   run-wizard.bat        (or: powershell -ExecutionPolicy Bypass -File DGXSparkWizard.ps1)
# Test:  powershell -File DGXSparkWizard.ps1 -Validate
param([switch]$Validate)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$script:KeyPath = Join-Path $env:USERPROFILE '.ssh\id_ed25519_sparkwizard'
$script:RepoDir = Split-Path -Parent $MyInvocation.MyCommand.Path

# ---------------------------------------------------------------- form
$form = New-Object System.Windows.Forms.Form
$form.Text = 'DGX Spark Wizard'
$form.Size = New-Object System.Drawing.Size(860, 640)
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedSingle'
$form.MaximizeBox = $false

$tabs = New-Object System.Windows.Forms.TabControl
$tabs.Location = New-Object System.Drawing.Point(10, 10)
$tabs.Size = New-Object System.Drawing.Size(835, 585)
$form.Controls.Add($tabs)

function New-Tab([string]$title) {
  $t = New-Object System.Windows.Forms.TabPage
  $t.Text = $title
  $tabs.TabPages.Add($t)
  return $t
}
function Add-Ctl($parent, $ctl, [int]$x, [int]$y, [int]$w, [int]$h) {
  $ctl.Location = New-Object System.Drawing.Point($x, $y)
  $ctl.Size = New-Object System.Drawing.Size($w, $h)
  $parent.Controls.Add($ctl)
  return $ctl
}

# ---- tab 1: prerequisites -------------------------------------------------
$tab1 = New-Tab '1. On the Spark'
$pre = New-Object System.Windows.Forms.TextBox
$pre.Multiline = $true; $pre.ReadOnly = $true; $pre.ScrollBars = 'Vertical'
$pre.Font = New-Object System.Drawing.Font('Segoe UI', 10)
Add-Ctl $tab1 $pre 12 12 800 530 | Out-Null
$pre.Text = @"
Do this ONCE on the Spark itself, with a monitor and keyboard plugged in.
After this the wizard does everything else from this PC.

1. Power it on and walk through the normal Ubuntu setup wizard
   (language, account). WRITE DOWN the username and password.

2. Open a Terminal (press the Ubuntu/Windows key, type: terminal).

3. Type these three lines (press Enter after each). When it asks for a
   password, type it - nothing appears on screen while you type. Normal.

      sudo apt update
      sudo apt install -y openssh-server
      sudo systemctl enable --now ssh

4. Find the Spark's address - type:

      hostname -I

   The first number (like 192.168.1.42) is what you enter on the next tab.

That's it. Unplug the monitor if you want. Go to tab 2.
"@

# ---- tab 2: connect -------------------------------------------------------
$tab2 = New-Tab '2. Connect'
Add-Ctl $tab2 (New-Object System.Windows.Forms.Label -Property @{Text='Spark address:'}) 15 22 100 20 | Out-Null
$txtHost = Add-Ctl $tab2 (New-Object System.Windows.Forms.TextBox) 120 20 170 24
Add-Ctl $tab2 (New-Object System.Windows.Forms.Label -Property @{Text='Username:'}) 310 22 75 20 | Out-Null
$txtUser = Add-Ctl $tab2 (New-Object System.Windows.Forms.TextBox) 388 20 130 24
$btnPair = Add-Ctl $tab2 (New-Object System.Windows.Forms.Button -Property @{Text='Pair (asks password once)'}) 540 16 190 32
$btnTest = Add-Ctl $tab2 (New-Object System.Windows.Forms.Button -Property @{Text='Test'}) 740 16 70 32
$log2 = New-Object System.Windows.Forms.TextBox
$log2.Multiline = $true; $log2.ReadOnly = $true; $log2.ScrollBars = 'Vertical'
$log2.Font = New-Object System.Drawing.Font('Consolas', 9)
Add-Ctl $tab2 $log2 15 65 795 475 | Out-Null

# ---- tab 3: provision -----------------------------------------------------
$tab3 = New-Tab '3. Build it'
$btnRun = Add-Ctl $tab3 (New-Object System.Windows.Forms.Button -Property @{Text='Run all steps'}) 15 12 150 34
$lblStep = Add-Ctl $tab3 (New-Object System.Windows.Forms.Label -Property @{Text='Steps are safe to re-run; finished work is skipped.'}) 180 20 600 20
$log3 = New-Object System.Windows.Forms.TextBox
$log3.Multiline = $true; $log3.ReadOnly = $true; $log3.ScrollBars = 'Vertical'
$log3.Font = New-Object System.Drawing.Font('Consolas', 9)
Add-Ctl $tab3 $log3 15 55 795 485 | Out-Null

# ---- tab 4: approve devices ----------------------------------------------
$tab4 = New-Tab '4. Approve devices'
$btnDevList = Add-Ctl $tab4 (New-Object System.Windows.Forms.Button -Property @{Text='Refresh list'}) 15 12 120 32
Add-Ctl $tab4 (New-Object System.Windows.Forms.Label -Property @{Text='Device id:'}) 150 20 70 20 | Out-Null
$txtDev = Add-Ctl $tab4 (New-Object System.Windows.Forms.TextBox) 222 17 300 24
$btnApprove = Add-Ctl $tab4 (New-Object System.Windows.Forms.Button -Property @{Text='Approve'}) 535 12 90 32
$btnReject  = Add-Ctl $tab4 (New-Object System.Windows.Forms.Button -Property @{Text='Reject'})  632 12 90 32
$log4 = New-Object System.Windows.Forms.TextBox
$log4.Multiline = $true; $log4.ReadOnly = $true; $log4.ScrollBars = 'Vertical'
$log4.Font = New-Object System.Drawing.Font('Consolas', 9)
Add-Ctl $tab4 $log4 15 55 795 485 | Out-Null

# ---- tab 5: done ----------------------------------------------------------
$tab5 = New-Tab '5. Use it'
$btnUrl = Add-Ctl $tab5 (New-Object System.Windows.Forms.Button -Property @{Text='Get dashboard link'}) 15 12 170 34
$log5 = New-Object System.Windows.Forms.TextBox
$log5.Multiline = $true; $log5.ReadOnly = $true; $log5.ScrollBars = 'Vertical'
$log5.Font = New-Object System.Drawing.Font('Consolas', 9)
Add-Ctl $tab5 $log5 15 55 795 485 | Out-Null

# ---------------------------------------------------------------- plumbing
$script:ActiveLog = $log2
function Log([string]$m) {
  $script:ActiveLog.AppendText(("[{0}] {1}`r`n" -f (Get-Date -Format 'HH:mm:ss'), $m))
  [System.Windows.Forms.Application]::DoEvents()
}
function Get-Target {
  $h = $txtHost.Text.Trim(); $u = $txtUser.Text.Trim()
  if (-not $h -or -not $u) { Log 'Enter the Spark address and username on tab 2 first.'; return $null }
  return "$u@$h"
}
function Invoke-SSH([string]$cmd, [int]$timeoutSec) {
  if (-not $timeoutSec) { $timeoutSec = 120 }
  $t = Get-Target; if (-not $t) { return $null }
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = 'ssh.exe'
  $psi.Arguments = ('-i "{0}" -o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=accept-new {1} "{2}"' -f $script:KeyPath, $t, ($cmd -replace '"','\"'))
  $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
  $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
  $p = [System.Diagnostics.Process]::Start($psi)
  $deadline = (Get-Date).AddSeconds($timeoutSec)
  while (-not $p.HasExited -and (Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds 250
    [System.Windows.Forms.Application]::DoEvents()
  }
  if (-not $p.HasExited) { $p.Kill(); Log ("(command timed out after {0}s)" -f $timeoutSec); return $null }
  $out = $p.StandardOutput.ReadToEnd(); $err = $p.StandardError.ReadToEnd()
  if ($p.ExitCode -ne 0 -and -not $out) { Log ('ssh: ' + (($err.Trim()) -split "`n" | Select-Object -First 1)) }
  return $out.TrimEnd()
}

# ---------------------------------------------------------------- actions
$btnPair.Add_Click({
  $script:ActiveLog = $log2
  $t = Get-Target; if (-not $t) { return }
  if (-not (Test-Path $script:KeyPath)) {
    $d = Split-Path $script:KeyPath
    if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d | Out-Null }
    & ssh-keygen -t ed25519 -f $script:KeyPath -N '""' -q
    Log 'Generated a dedicated SSH key.'
  }
  $pub = (Get-Content ($script:KeyPath + '.pub') -Raw).Trim()
  Log 'A console window opens - type the SPARK password once.'
  $installCmd = 'mkdir -p ~/.ssh && chmod 700 ~/.ssh && cat >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys && echo PAIRED'
  Start-Process cmd -ArgumentList ('/c echo {0} | ssh -o StrictHostKeyChecking=accept-new {1} "{2}" & pause' -f $pub, $t, $installCmd) -Wait
  if ((Invoke-SSH 'echo OK' 20) -match 'OK') { Log 'Paired - passwordless from here on. Go to tab 3.' }
  else { Log 'Pairing failed. Check address/username and that SSH is enabled (tab 1, step 3).' }
})
$btnTest.Add_Click({
  $script:ActiveLog = $log2
  $r = Invoke-SSH 'echo CONNECTED to $(hostname); uname -m' 20
  if ($r) { Log $r } else { Log 'Not reachable. Pair first, or re-check tab 1.' }
})

# provisioning steps. Each command is shipped to the Spark as a file (scp) and
# run with bash - no inline quoting games. Last line of output must be PASS.
function Invoke-SSHScript([string]$scriptText, [int]$timeoutSec) {
  $t = Get-Target; if (-not $t) { return $null }
  $tmp = [System.IO.Path]::GetTempFileName()
  $lf = $scriptText -replace "`r`n", "`n"
  [System.IO.File]::WriteAllText($tmp, $lf, (New-Object System.Text.UTF8Encoding($false)))
  & scp -q -i $script:KeyPath -o BatchMode=yes $tmp ("{0}:/tmp/wizard-step.sh" -f $t) 2>$null
  Remove-Item $tmp -ErrorAction SilentlyContinue
  return Invoke-SSH 'bash /tmp/wizard-step.sh' $timeoutSec
}

$s1 = @'
set -e
GPU=$(nvidia-smi --query-gpu=name --format=csv,noheader 2>/dev/null | head -1)
DOCKER=$(docker --version 2>/dev/null | head -1)
AVAIL=$(df -BG --output=avail / | tail -1 | tr -dc 0-9)
echo "gpu: ${GPU:-MISSING}  docker: ${DOCKER:-MISSING}  disk: ${AVAIL}G free"
if [ -n "$GPU" ] && [ -n "$DOCKER" ] && [ "$AVAIL" -ge 60 ]; then echo PASS; else echo FAIL; fi
'@

$s2 = @'
set -e
V=$(node --version 2>/dev/null | tr -dc 0-9. | cut -d. -f1)
if [ -n "$V" ] && [ "$V" -ge 20 ]; then echo "node $(node --version) already present"; echo PASS; exit 0; fi
curl -fsSL https://deb.nodesource.com/setup_22.x | sudo -E bash - >/dev/null 2>&1 && sudo apt-get install -y nodejs >/dev/null 2>&1
if node --version; then echo PASS; else echo FAIL; fi
'@

$s3 = @'
set -e
export PATH=$HOME/.npm-global/bin:$PATH
if command -v openclaw >/dev/null 2>&1; then echo "openclaw already present"; echo PASS; exit 0; fi
mkdir -p ~/.npm-global && npm config set prefix ~/.npm-global
grep -q npm-global ~/.bashrc || echo 'export PATH=$HOME/.npm-global/bin:$PATH' >> ~/.bashrc
npm install -g openclaw >/dev/null 2>&1
if command -v openclaw >/dev/null 2>&1; then echo PASS; else echo FAIL; fi
'@

$s4 = @'
set -e
export HF_HOME=$HOME/models/hf
if [ -d "$HF_HOME/hub/models--unsloth--Qwen3.8-27B-NVFP4" ] && [ -d "$HF_HOME/hub/models--Doopeworld--Qwen3.8-27B-DSpark-vLLM" ]; then
  SZ=$(du -s "$HF_HOME/hub/models--unsloth--Qwen3.8-27B-NVFP4" | cut -f1)
  if [ "$SZ" -gt 20000000 ]; then echo "model already downloaded"; echo PASS; exit 0; fi
fi
sudo apt-get install -y python3-venv >/dev/null 2>&1 || true
[ -f ~/hf-cli/bin/hf ] || { python3 -m venv ~/hf-cli && ~/hf-cli/bin/pip -q install -U "huggingface_hub[cli]"; }
~/hf-cli/bin/hf download unsloth/Qwen3.8-27B-NVFP4 >/dev/null 2>&1
~/hf-cli/bin/hf download Doopeworld/Qwen3.8-27B-DSpark-vLLM >/dev/null 2>&1
echo PASS
'@

$s5 = @'
set -e
mkdir -p ~/models/vllm-cache
cat > ~/start-ai.sh <<'EOS'
#!/usr/bin/env bash
docker rm -f my-ai 2>/dev/null
# VLLM_MARLIN_USE_ATOMIC_ADD=1 is MANDATORY on this chip: without it 4-bit
# output is silently WRONG (no error). Do not remove it.
docker run -d --name my-ai --restart unless-stopped \
  --gpus all --ipc host -p 0.0.0.0:8002:8002 \
  -e VLLM_MARLIN_USE_ATOMIC_ADD=1 \
  -e VLLM_USE_FLASHINFER_MOE_FP4=0 \
  -v $HOME/models/hf:/root/.cache/huggingface \
  -v $HOME/models/vllm-cache:/root/.cache/vllm \
  --entrypoint vllm vllm/vllm-openai:v0.27.1-aarch64 \
  serve unsloth/Qwen3.8-27B-NVFP4 \
  --served-model-name my-ai --host 0.0.0.0 --port 8002 \
  --max-model-len 262144 --gpu-memory-utilization 0.85 \
  --max-num-batched-tokens 16384 --enable-prefix-caching \
  --reasoning-parser qwen3 --tool-call-parser qwen3_xml \
  --enable-auto-tool-choice \
  --limit-mm-per-prompt.image 2 --limit-mm-per-prompt.video 0 \
  --speculative-config '{"method":"dspark","model":"Doopeworld/Qwen3.8-27B-DSpark-vLLM","num_speculative_tokens":7,"draft_sample_method":"probabilistic"}'
EOS
chmod +x ~/start-ai.sh
if curl -sf http://127.0.0.1:8002/health >/dev/null 2>&1; then echo "already serving"; echo PASS; exit 0; fi
~/start-ai.sh >/dev/null
# NOTE: right after "HTTP server started" the API accepts TCP but the engine is
# still loading, so requests get "connection reset by peer" for several minutes.
# That is normal. Only /v1/models returning JSON with the model id means ready.
for i in $(seq 1 130); do
  if curl -sf --max-time 5 http://127.0.0.1:8002/v1/models 2>/dev/null | grep -q '"id"'; then echo "serving after ~$((i*10))s"; echo PASS; exit 0; fi
  docker ps --format "{{.Names}}" | grep -qx my-ai || { docker logs --tail 5 my-ai 2>&1; echo FAIL; exit 0; }
  [ $((i % 6)) -eq 0 ] && echo "still loading (~$((i*10))s) - resets/empty replies are normal here"
  sleep 10
done
echo "not ready yet - likely still compiling; run this step again in a few minutes"
echo FAIL
'@

$s6 = @'
set -e
export PATH=$HOME/.npm-global/bin:$PATH
if openclaw config get agents.defaults.model.primary 2>/dev/null | grep -q "local/my-ai"; then echo "already wired"; echo PASS; exit 0; fi
openclaw onboard --non-interactive --accept-risk --auth-choice skip --skip-health --install-daemon >/dev/null 2>&1 || true
CTX=$(curl -s http://127.0.0.1:8002/v1/models | python3 -c 'import sys,json;print(json.load(sys.stdin)["data"][0]["max_model_len"])' 2>/dev/null)
[ -n "$CTX" ] || CTX=262144
cat <<EOP | openclaw config patch --stdin >/dev/null
{
  models: { providers: { local: {
    baseUrl: "http://127.0.0.1:8002/v1", apiKey: "local", api: "openai-completions",
    models: [ { id: "my-ai", name: "local/my-ai", reasoning: true, input: ["text","image"],
      contextWindow: $CTX, maxTokens: 32768,
      compat: { supportsTools: true, supportsUsageInStreaming: true } } ]
  } } },
  agents: { defaults: {
    model: { primary: "local/my-ai", fallbacks: [] },
    imageModel: "local/my-ai", timeoutSeconds: 3600,
    compaction: { midTurnPrecheck: { enabled: true }, memoryFlush: { enabled: true } }
  } }
}
EOP
openclaw config validate >/dev/null 2>&1 && echo "config valid (context $CTX)"
openclaw gateway start >/dev/null 2>&1 || true
echo PASS
'@

$s7 = @'
export PATH=$HOME/.npm-global/bin:$PATH
R=$(timeout 300 openclaw agent --local --agent main --session-id wizard-check -m "What is 8 times 9? Reply with just the number." 2>/dev/null | tail -3)
if echo "$R" | grep -q 72; then echo "agent answered: 72"; echo PASS; else echo "$R"; echo FAIL; fi
'@

$script:Steps = @(
  @{ n = 'Health check';                          t = 60;   c = $s1 }
  @{ n = 'Node.js';                               t = 300;  c = $s2 }
  @{ n = 'OpenClaw';                              t = 420;  c = $s3 }
  @{ n = 'Model download (25 GB - the long one)'; t = 3600; c = $s4 }
  @{ n = 'Start the AI (first boot ~10 min)';     t = 1500; c = $s5 }
  @{ n = 'Wire up OpenClaw';                      t = 600;  c = $s6 }
  @{ n = 'Prove it works';                        t = 420;  c = $s7 }
)

$btnRun.Add_Click({
  $script:ActiveLog = $log3
  $t = Get-Target; if (-not $t) { return }
  $btnRun.Enabled = $false
  try {
    $i = 0
    foreach ($s in $script:Steps) {
      $i++
      Log ('--- Step {0}/{1}: {2} ---' -f $i, $script:Steps.Count, $s.n)
      $out = Invoke-SSHScript $s.c $s.t
      if ($out) { foreach ($line in ($out -split "`n")) { if ($line -notmatch '^(PASS|FAIL)$') { Log ('    ' + $line.TrimEnd()) } } }
      if ($out -and $out -match '(?m)^PASS$') { Log ('    OK') }
      else { Log ('    FAILED - fix the issue above, then click Run all steps again (finished steps are skipped).'); break }
    }
    if ($i -eq $script:Steps.Count) { Log 'ALL DONE. Go to tab 4 to approve your browser, then tab 5.' }
  } finally { $btnRun.Enabled = $true }
})

$btnDevList.Add_Click({
  $script:ActiveLog = $log4
  $r = Invoke-SSH 'export PATH=$HOME/.npm-global/bin:$PATH; openclaw devices list 2>&1' 60
  if ($r) { Log $r } else { Log 'No output - is the gateway running? (tab 3 must be complete)' }
  Log 'Pending requests appear when a browser first opens the dashboard URL (tab 5).'
})
$btnApprove.Add_Click({
  $script:ActiveLog = $log4
  $id = $txtDev.Text.Trim(); if (-not $id) { Log 'Paste the device id first.'; return }
  Log (Invoke-SSH ('export PATH=$HOME/.npm-global/bin:$PATH; openclaw devices approve {0} 2>&1' -f $id) 60)
})
$btnReject.Add_Click({
  $script:ActiveLog = $log4
  $id = $txtDev.Text.Trim(); if (-not $id) { Log 'Paste the device id first.'; return }
  Log (Invoke-SSH ('export PATH=$HOME/.npm-global/bin:$PATH; openclaw devices reject {0} 2>&1' -f $id) 60)
})

$btnUrl.Add_Click({
  $script:ActiveLog = $log5
  $t = Get-Target; if (-not $t) { return }
  $helper = Join-Path $script:RepoDir 'scripts\openclaw-url.sh'
  $url = $null
  if (Test-Path $helper) {
    & scp -q -i $script:KeyPath -o BatchMode=yes $helper ("{0}:/tmp/openclaw-url.sh" -f $t) 2>$null
    $url = Invoke-SSH "sed -i 's/\r\$//' /tmp/openclaw-url.sh && export PATH=\$HOME/.npm-global/bin:\$PATH && bash /tmp/openclaw-url.sh --fix-origin --quiet" 90
  }
  if ($url -and $url -match 'token=') {
    Log ('Dashboard: ' + $url)
    Set-Clipboard -Value $url
    Log 'Copied to clipboard. This URL contains a password - do not share it.'
    Log 'Open it in your browser; if a pairing screen appears, approve it on tab 4.'
    Log ''
    Log 'For coding in VS Code / VSCodium, set up Cline with the spark-connect tool:'
    Log 'https://github.com/phastings503cm/spark-connect  (model id: my-ai, port 8002)'
  } else {
    Log 'No URL yet. Make sure tab 3 finished, then try again.'
  }
})

# ---------------------------------------------------------------- run
if ($Validate) {
  Write-Output ('VALIDATE OK - tabs: ' + $tabs.TabPages.Count + ', steps: ' + $script:Steps.Count)
  $form.Dispose()
  exit 0
}
[void]$form.ShowDialog()
