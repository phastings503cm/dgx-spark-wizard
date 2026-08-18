# dgx-spark-wizard

A Windows app that turns a **brand-new DGX Spark** (ASUS Ascent GX10 or the
NVIDIA model) into a working private AI box - model server, OpenClaw agent,
browser dashboard, device approval - **end to end over SSH**, with on-screen
instructions for the one thing you must do at the machine itself.

Download the latest release zip, unzip anywhere, double-click
**run-wizard.bat**. Nothing to install: it is PowerShell + the ssh.exe that
ships with Windows 10/11.

## What it does

| Tab | What happens |
| --- | --- |
| **1. On the Spark** | The only manual part, shown on screen: run Ubuntu's setup wizard and paste three lines to enable SSH. |
| **2. Connect** | Generates a dedicated SSH key and pairs it - you type the Spark's password once, ever. |
| **3. Build it** | Runs the whole install over SSH with a live log: health check -> Node.js -> OpenClaw -> 25 GB model download -> vLLM server (correct GB10 flags) -> OpenClaw wired to the local model with sane timeouts -> a real end-to-end agent test that must answer correctly. Every step is idempotent: if one fails, fix it and click Run again - finished work is skipped. |
| **4. Approve devices** | OpenClaw holds unknown browsers for approval. This tab lists pending devices and approves/rejects them - the part everyone gets stuck on. |
| **5. Use it** | Fetches your dashboard URL (gateway port + auth token discovered live on the box, origin auto-allow-listed) and copies it to the clipboard. |

## What ends up on the Spark

- 4-bit **Qwen3.8-27B** (text + vision + tool calling, 256K context) served by
  vLLM on port 8002, auto-restarting on reboot
- `VLLM_MARLIN_USE_ATOMIC_ADD=1` set - **mandatory** on this chip: without it
  4-bit output is silently wrong, with no error
- **OpenClaw** installed natively, gateway as a service, agent defaulting to
  the local model with an agent timeout sized for local-model speeds
- A verified working agent: the wizard's last step asks it 8x9 and requires 72

## After the wizard

- Chat in the browser via the tab-5 link, or on the Spark: `openclaw chat`
- Code against it from VS Code / VSCodium:
  [spark-connect](https://github.com/phastings503cm/spark-connect)
  (Base URL `http://SPARK_IP:8002/v1`, model `my-ai`)
- If agent tasks ever die halfway:
  [fix-openclaw](https://github.com/phastings503cm/fix-openclaw)

## Notes

- The model download is ~25 GB; that step legitimately takes 30-45 minutes.
- First model start compiles kernels for ~10 minutes. The wizard waits.
- `docs/DGX-Spark-AI-Setup-Guide.pdf` is the same setup as a printable manual
  walkthrough, if you would rather do it by hand.

MIT. Serving recipe credit: 0xBakeer/Qwen3.8-27B-4-bit-on-a-single-DGX-Spark.
