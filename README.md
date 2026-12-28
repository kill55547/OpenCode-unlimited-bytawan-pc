# tawan opencode unlimited — PC

พอร์ตอย่างเป็นทางการของ **tawan opencode unlimited** สำหรับ Windows แบบเนทีฟ (ไม่ต้องใช้ WSL / proot / Docker) มาพร้อม OpenCode CLI, Unlimited Proxy และ OpenRouter Bridge ในชุดเดียว

- **โหมด 1 — Unlimited Proxy**: ใช้โมเดลฟรีผ่านพร็อกซี่ในเครื่องที่ `127.0.0.1:8080` พร้อม WebUI ที่ `127.0.0.1:8081`
- **โหมด 2 — Dual Gateway**: เพิ่ม OpenRouter Bridge ที่ `127.0.0.1:8085` ใช้ API key ของคุณเองคู่กับโมเดลฟรี
- โมเดลเริ่มต้น: `tawan-unlimited/deepseek-v4.1-flash-free`
- ใช้ได้ทั้ง CLI และแอป OpenCode Desktop / `opencode.exe` โดย proxy เริ่มเองตอน login
- รองรับ Windows x64 และ ARM64, ไม่ต้องใช้สิทธิ์ Administrator

## ความต้องการของระบบ

| รายการ | รายละเอียด |
|---|---|
| ระบบปฏิบัติการ | Windows 10 เวอร์ชัน 1803 ขึ้นไป หรือ Windows 11 |
| สถาปัตยกรรม | x64 (`amd64`) หรือ ARM64 |
| PowerShell | Windows PowerShell 5.1 ขึ้นไป |
| สิทธิ์ | ผู้ใช้ทั่วไป (ไม่ต้อง Admin) |
| `tar.exe` | มาพร้อม Windows 10 1803+ / Windows 11 (ใช้แตกไฟล์ OpenCode CLI) |
| Python 3 | ต้องใช้สำหรับโหมด 2 (OpenRouter Bridge) และคำสั่งฐานข้อมูล; โหมด 1 ใช้ได้โดยไม่ต้องมี Python |
| อินเทอร์เน็ต | ใช้ตอนติดตั้งและอัปเดต (ดาวน์โหลดจาก npm registry และ GitHub) |
| พื้นที่ว่าง | แนะนำอย่างน้อย 1 GB |

## ติดตั้ง

เปิด **PowerShell** (ไม่ต้อง Run as Administrator) แล้วรัน:

```powershell
$url = 'https://raw.githubusercontent.com/kill55547/OpenCode-unlimited-bytawan-pc/main/install.ps1'
$out = Join-Path $env:TEMP 'tawan-install.ps1'
Invoke-WebRequest -UseBasicParsing $url -OutFile $out
Invoke-WebRequest -UseBasicParsing "$url.sha256" -OutFile "$out.sha256"

$expected = ((Get-Content "$out.sha256" -Raw).Trim() -split '\s+')[0]
$actual = (Get-FileHash $out -Algorithm SHA256).Hash.ToLowerInvariant()
if ($actual -ne $expected.ToLowerInvariant()) { throw "install.ps1 checksum mismatch" }

& $out
```

หรือดาวน์โหลด `install.ps1` และ `install.ps1.sha256` จากหน้า Releases / raw GitHub มาตรวจ SHA-256 เองแล้วรัน:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\install.ps1
```

ตัวติดตั้งจะ:

1. ดาวน์โหลดและตรวจ SHA-512 ของ OpenCode CLI `1.19.5` และ SHA-256 ของ Unlimited Proxy engine `v1.5.2`
2. ติดตั้งไฟล์ลง `%USERPROFILE%\.tawan-unlimited\bin`
3. แพตช์ OpenCode CLI สำหรับชื่อโมเดล GLM ที่รองรับ
4. สร้าง/รวมค่า config เดิม (รักษา key ที่ผู้ใช้เพิ่มเอง และ normalize ค่ากำหนดหลักของชุดนี้) พร้อมสำรอง config/ฐานข้อมูลเดิมไว้ที่ `%USERPROFILE%\.tawan-unlimited\backups\preinstall-*`
5. เพิ่ม `%USERPROFILE%\.tawan-unlimited\bin` เข้า User PATH
6. สร้าง shortcut เริ่ม proxy (และ bridge ถ้ามี API key) อัตโนมัติตอน Windows login ที่ `%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\tawan-unlimited-proxy.lnk`
7. สตาร์ท Unlimited Proxy และ watchdog (ถ้าไม่ระบุ `-NoStart`)
8. เขียน `state\install.json` และ `state\manifest.sha256`

### ตัวเลือกของ installer

| พารามิเตอร์ | ความหมาย |
|---|---|
| `-SourceRef main` | ref/branch/tag ของ repo ที่ใช้ดาวน์โหลด `src/` (ค่าเริ่มต้น `main`) |
| `-SourceBaseUrl URL` | ใช้ base URL กำหนดเองแทน raw GitHub เช่น `https://raw.githubusercontent.com/user/repo/main` |
| `-NoStart` | ไม่สตาร์ทบริการหลังติดตั้ง |
| `-NoPath` | ไม่แก้ User PATH |
| `-NoAutoStart` | ไม่สร้าง startup shortcut (proxy จะไม่เริ่มเองตอน login) |

หลังติดตั้งให้เปิด **terminal ใหม่** เพื่อให้คำสั่ง `opencode` ใช้งานได้

## ใช้กับ OpenCode Desktop / แอป `opencode.exe`

ไม่ต้องเปิด terminal หรือรัน `opencode` ทิ้งไว้ก่อน — เปิดแอป OpenCode ได้เลย:

- ตัวติดตั้งสร้าง config ที่ `%USERPROFILE%\.config\opencode\opencode.jsonc` ซึ่งแอป OpenCode Desktop ใช้ร่วมกับ CLI
- shortcut `tawan-unlimited-proxy.lnk` ใน Startup จะสตาร์ท Unlimited Proxy, watchdog และ OpenRouter Bridge (ถ้ามีคีย์) แบบซ่อนหน้าต่างทุกครั้งที่ login
- หลังติดตั้งครั้งแรก installer จะสตาร์ท proxy ให้ทันที ถ้าเพิ่ง login ใหม่แล้วเปิดแอปเร็วมาก ให้รอไม่กี่วินาที หรือเช็กด้วย `opencode-proxy status`
- ถ้า proxy ไม่ทำงาน ให้รัน `opencode-proxy start` หรือ `opencode doctor --fix` (จะสร้าง startup shortcut กลับมาให้ ถ้าไฟล์ `autostart.ps1` ยังอยู่)
- ถ้าไม่ต้องการให้เริ่มเองตอน login ให้ใช้ตัวเลือก `-NoAutoStart` ตอนติดตั้ง หรือลบ shortcut ข้างต้น

## เริ่มใช้งาน

```powershell
opencode
```

จะแสดงเมนู:

- `[1]` Unlimited Proxy Mode
- `[2]` Dual Gateway Mode (จะถาม OpenRouter API key ครั้งแรกและบันทึกไว้)
- `[D]` Doctor / repair
- `[B]` Backup list
- `[U]` Update installer
- `[Q]` Quit

ข้ามเมนูได้ทันที:

```powershell
opencode --mode 1          # หรือ -1
opencode --mode 2          # หรือ -2
opencode -1 run "hello"    # ส่ง argument ต่อให้ OpenCode CLI
opencode run "อธิบายโค้ดนี้"
```

ตั้งค่าโหมดเริ่มต้นถาวรผ่าน environment variable:

```powershell
[Environment]::SetEnvironmentVariable('OPENCODE_MODE', '1', 'User')
```

### OpenRouter API key (โหมด 2)

- ถามครั้งแรกตอนเปิดโหมด 2 และบันทึกลง `%USERPROFILE%\.config\openrouter-bridge\config.json` (`default_api_key`)
- หรือตั้ง environment variable `OPENROUTER_API_KEY`
- รูปแบบคีย์: `sk-or-v1-...`
- ตรวจ/แก้ไขได้ที่ `%USERPROFILE%\.config\openrouter-bridge\config.json`

## คำสั่งที่ใช้บ่อย

| คำสั่ง | หน้าที่ |
|---|---|
| `opencode` | เมนูหลัก |
| `opencode -1` / `--mode 1` | เปิดโหมด Unlimited Proxy |
| `opencode -2` / `--mode 2` | เปิดโหมด Dual Gateway |
| `opencode config validate` | ตรวจ `opencode.jsonc` ว่าโมเดลครบ 9 ตัวและไม่มี `subq-savant-1.4-free` |
| `opencode config path` | แสดงตำแหน่ง `opencode.jsonc` |
| `opencode doctor` | ตรวจระบบทั้งหมดโดยไม่แก้ไข |
| `opencode doctor --fix` / `opencode repair` | ตรวจและซ่อม config, wrapper, PATH, service, DB, manifest |
| `opencode backup` | สำรอง config + storage + `opencode.db` |
| `opencode backup mylabel` | สำรองพร้อมป้ายชื่อ |
| `opencode backup --no-db` | สำรองโดยไม่รวมฐานข้อมูล |
| `opencode backup list` | ดู backup ที่สร้างเอง |
| `opencode backup list --all` | ดูทั้งหมดรวม `preinstall-*` และ `update-*` |
| `opencode backup restore latest` | คืนค่าจาก backup ล่าสุด |
| `opencode backup restore <name>` | คืนค่าจาก backup ที่ระบุ |
| `opencode backup prune [N]` | เก็บ backup ใหม่สุด N ชุด (ค่าเริ่มต้น 5) |
| `opencode db info` | ดูขนาด DB/WAL, integrity, จำนวนแถว |
| `opencode db checkpoint` | ทำ WAL checkpoint |
| `opencode db repair` | ตรวจ, optimize, VACUUM และตรวจซ้ำ |
| `opencode db vacuum` | คืนพื้นที่ไฟล์ DB |
| `opencode db prune --days 30 --dry-run` | ดูตัวอย่างการลบ session เก่า |
| `opencode db prune --days 30 --vacuum` | ลบ session เก่าและคืนพื้นที่ |
| `opencode update check` | เช็กว่ามีเวอร์ชันใหม่หรือไม่ |
| `opencode update status` | ดูสถานะจาก cache |
| `opencode update apply` | อัปเดตแบบ transactional พร้อม snapshot และ rollback |
| `opencode update skip` | ข้ามการแจ้งเตือนเวอร์ชันล่าสุด |
| `opencode uninstall` | ถอนการติดตั้ง (เก็บ config/data/backup) |
| `opencode uninstall --purge` | ถอนการติดตั้งและลบ config/data/backup ทั้งหมด |
| `opencode kill` | หยุด proxy, watchdog และ bridge |

### จัดการ Proxy และ Bridge โดยตรง

```powershell
opencode-proxy status
opencode-proxy start | stop | restart | kill
opencode-proxy test deepseek-v4.1-flash-free
opencode-proxy logs -f
opencode-proxy logs watchdog
opencode-proxy watchdog | watchdog-stop | watchdog-status

openrouter-bridge status
openrouter-bridge start | stop | restart
openrouter-bridge test anthropic/claude-3.7-sonnet
openrouter-bridge logs -f
```

## โมเดลที่รองรับ

| Model ID | Context | Output |
|---|---:|---:|
| `deepseek-v4.1-flash-free` | 200,000 | 32,000 |
| `big-pickle` | 200,000 | 32,000 |
| `nemotron-3.5-lightning-free` | 262,144 | 262,144 |
| `nemotron-3.5-super-vl-free` | 1,048,576 | 131,072 |
| `mimo-v2.6-flash-free` | 200,000 | 32,000 |
| `flint-v1.1-free` | 262,144 | 262,144 |
| `hy4-flash-free` | 1,048,576 | 65,536 |
| `iceman-free` | 262,144 | 131,072 |
| `muse-ember-1.1-free` | 1,048,576 | 270,000 |

- Provider: `tawan-unlimited`
- Base URL: `http://127.0.0.1:8080/v1`
- API key ภายในเครื่อง: `local-test-key`
- Alias: `deepseek-1214` → `deepseek-v4.1-flash-free`
- Reasoning variants: `Default`, `minimal`, `low`, `medium`, `high`, `xhigh`, `max` (ส่งเป็น `reasoning_effort`; ไม่ระบุจะใช้ค่าเริ่มต้น `high`)
- ค่า compaction เริ่มต้น: `auto: true`, `prune: true`, `buffer: 4000`, `keep.tokens: 2000`
- `subq-savant-1.4-free` ถูกถอดออกจาก config โดยเจตนา

ไฟล์ตัวอย่างทั้งหมดอยู่ใน repo:

- `config.example.json` — Unlimited Proxy
- `bridge.example.json` — OpenRouter Bridge
- `opencode.example.jsonc` — OpenCode CLI

## ตำแหน่งไฟล์

| สิ่งที่ติดตั้ง | ตำแหน่ง |
|---|---|
| โปรแกรมและสคริปต์ | `%USERPROFILE%\.tawan-unlimited\bin` |
| state / manifest / update cache | `%USERPROFILE%\.tawan-unlimited\state` |
| backup ทั้งหมด | `%USERPROFILE%\.tawan-unlimited\backups` |
| OpenCode config | `%USERPROFILE%\.config\opencode\opencode.jsonc` |
| Proxy config | `%USERPROFILE%\.opencode-proxy\config.json` |
| Proxy log / PID | `%USERPROFILE%\.opencode-proxy\` |
| Bridge config | `%USERPROFILE%\.config\openrouter-bridge\config.json` |
| Bridge script | `%USERPROFILE%\.local\share\openrouter-bridge\bridge.py` |
| Bridge log / PID | `%USERPROFILE%\.local\state\openrouter-bridge\` |
| OpenCode data / DB | `%USERPROFILE%\.local\share\opencode\` |
| Auto-start script | `%USERPROFILE%\.tawan-unlimited\bin\autostart.ps1` |
| Startup shortcut | `%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\tawan-unlimited-proxy.lnk` |

พอร์ตเริ่มต้น (ผูกกับ `127.0.0.1` เท่านั้น):

- `8080` — Unlimited Proxy API (`/v1`) และ `/healthz`
- `8081` — Proxy WebUI (`admin` / `changeme-changeme` ค่าเริ่มต้น; ควรเปลี่ยนถ้าจำเป็น)
- `8085` — OpenRouter Bridge (`/v1`, `/healthz`)

## อัปเดต

```powershell
opencode update check
opencode update apply
```

- ตรวจ `VERSION` จาก raw GitHub `main` และ jsDelivr แล้วเลือกเวอร์ชันที่สูงกว่า
- `apply` ดาวน์โหลด `install.ps1` + `install.ps1.sha256`, ตรวจ SHA-256, หยุดบริการ, snapshot config/DB ลง `backups\update-*`, รัน installer และตรวจ `state\install.json`
- ถ้าอัปเดตไม่สำเร็จ จะคืนค่า config และฐานข้อมูลจาก snapshot โดยอัตโนมัติ
- เก็บ snapshot ของ update ใหม่สุด 2 ชุด, `preinstall-*` 5 ชุด, backup ที่สร้างเอง 5 ชุด
- ปิดการแจ้งเตือนอัปเดตอัตโนมัติ: ตั้ง `OPENCODE_NO_UPDATE_CHECK=1` หรือสร้างไฟล์ `%USERPROFILE%\.tawan-unlimited\state\no-update-check`

## แก้ปัญหาเบื้องต้น

```powershell
opencode doctor
opencode doctor --fix
opencode-proxy logs 40
openrouter-bridge logs 40
```

- **`opencode` ไม่พบ**: เปิด terminal ใหม่หลังติดตั้ง หรือรัน `opencode repair` (จะเพิ่ม PATH ให้) หรือเช็ก `%USERPROFILE%\.tawan-unlimited\bin` ด้วยมือ
- **OpenCode Desktop / `opencode.exe` ใช้โมเดลไม่ได้**: เช็ก `opencode-proxy status` และ `http://127.0.0.1:8080/healthz`; ถ้า proxy หยุดให้รัน `opencode-proxy start` และซ่อม auto-start ด้วย `opencode doctor --fix`
- **พอร์ตชน**: ตรวจว่ามีโปรแกรมอื่นใช้ `8080`, `8081`, `8085` หรือไม่
- **โหมด 2 ไม่สตาร์ท**: ต้องมี Python 3 ใน PATH และมี OpenRouter API key; ติดตั้ง Python จาก python.org แล้วเปิด terminal ใหม่
- **`tar.exe` ไม่พบ**: ต้องเป็น Windows 10 1803+ หรือ Windows 11
- **Execution policy บล็อก**: ใช้ `powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1`
- **Proxy ไม่ตอบ**: ดู `opencode-proxy logs` และเช็ก `/healthz` ที่ `http://127.0.0.1:8080/healthz`
- **config เสีย**: `opencode doctor --fix` จะสำรองไฟล์เสียเป็น `.invalid-<เวลา>.bak` แล้วคืนค่าจาก backup ล่าสุดที่ยังใช้ได้
- **DB มีปัญหา**: ปิด OpenCode ก่อน แล้วรัน `opencode backup` จากนั้น `opencode db repair` หรือ `opencode db checkpoint`

## ถอนการติดตั้ง

```powershell
opencode uninstall
# หรือข้ามคำถาม
opencode uninstall --yes

# ลบ config, session data, proxy/bridge config และ backup ทั้งหมดด้วย
opencode uninstall --purge
```

- ค่าเริ่มต้น: ลบเฉพาะโปรแกรม สคริปต์ wrappers, PATH entry, startup shortcut, runtime state และ bridge script — เก็บ `opencode.jsonc`, proxy/bridge config, ข้อมูล OpenCode และ backups ไว้
- `--purge`: ลบโฟลเดอร์ `~/.config/opencode`, `~/.local/share/opencode`, `~/.opencode-proxy`, `~/.config/openrouter-bridge`, `~/.local/share/openrouter-bridge`, `~/.local/state/openrouter-bridge` และ backup ทั้งหมด (จะถามยืนยันด้วยการพิมพ์ `PURGE`)
- ต้องปิด OpenCode CLI ก่อนถอนการติดตั้ง

## โครงสร้าง repo

```text
.
├── install.ps1              # ตัวติดตั้ง Windows + ตรวจ checksum
├── install.ps1.sha256       # SHA-256 ของ install.ps1
├── VERSION                  # เวอร์ชัน installer / CLI / engine
├── config.example.json      # ตัวอย่าง proxy config
├── bridge.example.json      # ตัวอย่าง bridge config
├── opencode.example.jsonc   # ตัวอย่าง OpenCode config
└── src
    ├── common.ps1           # path, helper, JSONC, process, update helpers
    ├── config.ps1           # default config และ normalization
    ├── binary.ps1           # GLM binary patch
    ├── proxy.ps1            # Unlimited Proxy manager + watchdog
    ├── bridge.ps1           # OpenRouter Bridge manager
    ├── bridge.py            # HTTP/1.1 SSE bridge (Python stdlib)
    ├── db_tools.py          # SQLite backup/restore/repair/prune
    ├── backup.ps1           # backup/restore/prune + db wrapper
    ├── launcher.ps1         # เมนู / mode routing / update nudge
    ├── autostart.ps1        # เริ่ม proxy/bridge แบบซ่อนหน้าต่างตอน login
    ├── doctor.ps1           # ตรวจและซ่อมระบบ
    ├── update.ps1           # ตรวจ/อัปเดต/rollback
    └── uninstall.ps1        # ถอนการติดตั้ง
```

## เครดิต

- พอร์ต Windows จากโปรเจกต์ Android `kill55547/OpenCode-unlimited-bytawan`
- ผู้สร้าง: `@tawan_v1noban`
- สัญญาอนุญาต: MIT (ดู `LICENSE`)
