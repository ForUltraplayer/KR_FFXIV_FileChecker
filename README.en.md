# FFXIV File Repair Script

[한국어](README.md)

A PowerShell script that repairs damaged or missing game files for the Korean Final Fantasy XIV client.

## Requirements

- Windows 10 or later
- Administrator rights
- Internet connection

## Installation

### 1. Install PowerShell 7 (if you don't have it)

```powershell

winget install Microsoft.PowerShell

```

### 2. Set the execution policy

```powershell

Set-ExecutionPolicy RemoteSigned -Scope CurrentUser

```

### 3. Unblock the script file

After downloading the script, save it in the game folder (`game/`), open PowerShell in that folder and run:

```powershell

Unblock-File .\patch.ps1

```

## 🚀 Usage

### Basic usage

1. **Close the game and the launcher**
2. Go to the game folder (`game/`)
3. Put the script there and run it

```powershell

pwsh .\patch.ps1

```

### Advanced options

**Faster downloads (example: 16 parallel downloads):**

```powershell

pwsh .\patch.ps1 -Parallel 16

```

## 📺 Example output

```
=== Downloading ===

[01] 020501.win32.dat0          ████████████░░░░░░░░ 60%  2.1GB/3.6GB   45.2 MB/s
[02] 00008.bk2                  ██████████████░░░░░░ 72%  280MB/387MB   38.4 MB/s
[03] ffxiv_dx11.exe             ████░░░░░░░░░░░░░░░░ 20%   10MB/50MB    12.3 MB/s
[04] 030500.win32.dat0          ██████░░░░░░░░░░░░░░ 31%  650MB/2.1GB   51.2 MB/s

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
Progress: 15/224 completed | Queue: 200 waiting | Active: 4/8 | Speed: 54.88 MB/s
```

## 📝 How it works

1. **File check**

   - Downloads the latest file list from the server
   - Checks the size and MD5 hash of each local file
   - Builds a list of damaged or missing files

2. **Parallel download**

   - Downloads only the damaged files
   - Downloads several files at the same time
   - Updates progress every 0.5 seconds (the screen may flicker)

3. **Applying the files**
   - Downloaded files are saved in a `game-<version>` folder
   - You copy them into the `game` folder yourself

## ⚠️ Notes

- The script fetches the base version files **without minor patches or hotfixes** (for example 7.0 / 7.1, not 7.25)
- Running it on a hotfixed install may remove the hotfix
- `nvngx_dlss.dll` (NVIDIA DLSS) is excluded from the check
- Download speed depends on your network
- On a 100 Mbps connection, a value above 4 is not recommended

## 🔄 Applying the downloaded files

When the download finishes:

1. Open the `game-<version>` folder created next to the `game` folder
2. **Select all** of its contents
3. **Copy** them into the `game` folder, overwriting existing files
4. When asked about overwriting, choose **Replace all**

## 🐛 Troubleshooting

### "Execution policy" error

```powershell

pwsh -ExecutionPolicy Bypass .\patch.ps1

```

### A download failed

Run the script again and **only the failed files** are downloaded again.

### Progress is not shown

- Check that PowerShell 7 is installed
- On PowerShell 5.1 the script is slower and the progress display may look different

## 📄 License

This script is released under the MIT License ([LICENSE](LICENSE)). The game files themselves are the intellectual property of Square Enix.

## 🙋 FAQ

**Q: Can it replace the official launcher?**  
A: No. This tool is **for file repair only**. Use the official launcher for normal game updates.

**Q: Is it safe?**  
A: It downloads the file list and the files from the official Korean server (`fcdp.ff14.co.kr`) over HTTPS, and stops without downloading anything if the list points to another host or to a file name outside the game folder. Downloaded files are checked for size and MD5 hash and saved in a separate folder; you copy them into the game folder yourself.

**Q: I want to download every file again**  
A: Add the `-Force` option (not implemented in the current version)

---

**⚡ Quick start:**

```powershell
winget install Microsoft.PowerShell
Set-ExecutionPolicy RemoteSigned -Scope CurrentUser
Unblock-File .\patch.ps1
pwsh .\patch.ps1
```
