# new-pc-setup.ps1 - New PC Setup wrapper around Chris Titus WinUtil
# Run on a new PC (PowerShell):
#   irm https://raw.githubusercontent.com/jace-aeTech/newpc-setup/main/new-pc-setup.ps1 | iex

# ---------- Settings ----------
$Repo       = "https://raw.githubusercontent.com/jace-aeTech/newpc-setup/main"
$UpdateApps = $true    # run winget upgrade --all + ask the Store to update its apps

# Bloat to remove. Wildcards (*) are allowed. Lenovo Vantage and Dell Command Update are NOT matched on purpose.
$RemoveApps = @(
    "Dell Optimizer*", "*SupportAssist*",                                  # Dell
    "Lenovo Now*", "Lenovo Vantage Now*", "Lenovo AI Now*", "Lenovo Arena*",  # Lenovo
    "*McAfee*"                                                             # McAfee (all editions, WebAdvisor, etc.)
)
$RemoveAppx = @("*DellOptimizer*", "*SupportAssist*", "*LenovoNow*", "*McAfee*")   # Store-style (UWP) versions

# ---------- aeTechnology banner + confirmation ----------
function Show-Banner {
    $art = @'
             _____         _                 _
  __ _  ___ |_   _|__  ___| |__  _ __   ___ | | ___   __ _ _   _
 / _` |/ _ \  | |/ _ \/ __| '_ \| '_ \ / _ \| |/ _ \ / _` | | | |
| (_| |  __/  | |  __/ (__| | | | | | | (_) | | (_) | (_| | |_| |
 \__,_|\___|  |_|\___|\___|_| |_|_| |_|\___/|_|\___/ \__, |\__, |
                                                     |___/ |___/
'@
    $split = 12
    Write-Host ""
    foreach ($line in ($art -split "`r?`n")) {
        $l = $line.PadRight($split)
        Write-Host $l.Substring(0, $split) -NoNewline -ForegroundColor Cyan   # "ae"
        Write-Host $l.Substring($split) -ForegroundColor Gray                 # "Technology"
    }
    Write-Host "                        .....built on trust." -ForegroundColor Cyan
    Write-Host ""
}
Show-Banner
if ($env:AETECH_CONFIRMED -ne '1') {
    Write-Host "This will run Windows tweaks, remove bloatware, and install updates on this PC." -ForegroundColor Yellow
    $answer = Read-Host "Run aeTech New PC Setup? (Y/N)"
    if ($answer -notmatch '^[Yy]') { Write-Host "Cancelled."; return }
}

# ---------- Elevate if needed ----------
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Start-Process powershell -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"`$env:AETECH_CONFIRMED='1'; irm '$Repo/new-pc-setup.ps1' | iex`""
    return
}

function Step($msg) { Write-Host "`n=== $msg ===" -ForegroundColor Cyan }
function Set-Reg($Path, $Name, $Value, $Type = "DWord") {
    if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
    Set-ItemProperty -Path $Path -Name $Name -Value $Value -Type $Type
}

# ---------- 1. Chris Titus tweaks (from preconfigscript.json) ----------
Step "Windows tweaks"
$winutil = irm "https://christitus.com/win"
# Hide WinUtil's own ASCII banner. If WinUtil ever changes the banner so this no longer matches,
# nothing is removed and the script simply runs with the banner showing.
$winutil = [regex]::Replace($winutil, '(?s)Write-Host @"\s*\r?\n\s*C{5,}T{5,}.*?\r?\n"@', '', 1)
& ([ScriptBlock]::Create($winutil)) -Config "$Repo/preconfigscript.json"

# ---------- 1b. Bloat removal ----------
Step "Bloat removal"
$uninstallKeys = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
                 "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*"
function Get-BloatMatches {
    Get-ItemProperty $uninstallKeys -ErrorAction SilentlyContinue | Where-Object {
        $n = $_.DisplayName
        $n -and ($RemoveApps | Where-Object { $n -like $_ })
    }
}
foreach ($app in Get-BloatMatches) {
    Write-Host "Removing: $($app.DisplayName)"
    try {
        if ($app.UninstallString -match '(?i)msiexec') {
            $guid = [regex]::Match($app.UninstallString, '\{[0-9A-Fa-f-]+\}').Value
            Start-Process msiexec -ArgumentList "/x $guid /qn /norestart" -Wait
        } elseif ($app.QuietUninstallString) {
            Start-Process cmd -ArgumentList "/c $($app.QuietUninstallString)" -Wait
        } else {
            Write-Warning "  No silent uninstaller found - remove manually: $($app.DisplayName)"
        }
    } catch { Write-Warning "  Failed: $($_.Exception.Message)" }
}
foreach ($pattern in $RemoveAppx) {
    Get-AppxPackage -AllUsers -Name $pattern -ErrorAction SilentlyContinue | ForEach-Object {
        Write-Host "Removing Store app: $($_.Name)"
        Remove-AppxPackage -Package $_.PackageFullName -AllUsers -ErrorAction SilentlyContinue
    }
}
$left = @(Get-BloatMatches)
if ($left.Count) { Write-Warning "Still installed (remove manually): $($left.DisplayName -join ', ')" }

# ---------- 2. Start menu recommendations OFF, Bing search OFF ----------
Step "Start menu recommendations and Bing search off"
try {
    Set-Reg "HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Start"     "HideRecommendedSection" 1
    Set-Reg "HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Education" "IsEducationEnvironment"  1
    Set-Reg "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer"              "HideRecommendedSection" 1
    # HKCU = the account running this script. Run it from the account that will be used on the PC.
    Set-Reg "HKCU:\Software\Microsoft\Windows\CurrentVersion\Search"          "BingSearchEnabled"      0
    Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue   # Explorer restarts itself
} catch { Write-Warning "Start menu settings failed: $($_.Exception.Message)" }

# ---------- 3. Time zone: let Windows set it automatically ----------
Step "Automatic time zone"
try {
    # Needs Location services ON (your OOBE step leaves it on)
    Set-Reg "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\location" "Value" "Allow" "String"
    Set-Reg "HKLM:\SYSTEM\CurrentControlSet\Services\tzautoupdate" "Start" 3     # 3 = manual/on-demand = automatic time zone ON
    Start-Service tzautoupdate -ErrorAction SilentlyContinue
    Start-Service w32time -ErrorAction SilentlyContinue
    w32tm /resync /force | Out-Null
} catch { Write-Warning "Automatic time zone failed: $($_.Exception.Message)" }

# ---------- 4. Updates ----------
Step "Windows Update (including other Microsoft products and optional/driver updates)"
try {
    Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force | Out-Null
    Set-PSRepository -Name PSGallery -InstallationPolicy Trusted
    Install-Module PSWindowsUpdate -Force
    Import-Module PSWindowsUpdate
    # Turns on "Receive updates for other Microsoft products"
    Add-WUServiceManager -ServiceID 7971f918-a847-4430-9279-4a52d1efe18d -AddServiceFlag 7 -Confirm:$false | Out-Null
    Install-WindowsUpdate -MicrosoftUpdate -AcceptAll -IgnoreReboot
} catch { Write-Warning "Windows Update failed: $($_.Exception.Message)" }

if ($UpdateApps) {
    Step "Store and app updates"
    try {
        # Ask the Microsoft Store to scan for app updates
        Get-CimInstance -Namespace "root\cimv2\mdm\dmmap" -ClassName "MDM_EnterpriseModernAppManagement_AppManagement01" |
            Invoke-CimMethod -MethodName UpdateScanMethod | Out-Null
    } catch { Write-Warning "Store update scan failed: $($_.Exception.Message)" }
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        winget upgrade --all --silent --accept-package-agreements --accept-source-agreements
    }
}

$dcu = "C:\Program Files\Dell\CommandUpdate\dcu-cli.exe"
if (Test-Path $dcu) {
    Step "Dell Command Update"
    & $dcu /applyUpdates -silent -reboot=disable
}

# Lenovo Vantage has no command-line mode, so just open it for a manual update check
$vantage = Get-StartApps | Where-Object Name -like "*Vantage*" | Select-Object -First 1
if ($vantage) {
    Step "Lenovo Vantage (opening - click Check for updates)"
    Start-Process "shell:AppsFolder\$($vantage.AppID)"
}

# ---------- 5. Review ----------
Step "Review"
Write-Host "Time zone is now: $((Get-TimeZone).Id)  - confirm it looks right" -ForegroundColor Yellow
try {
    Get-CimInstance Win32_StartupCommand | Select-Object Name, Command, Location, User |
        Out-GridView -Title "Startup apps - $env:COMPUTERNAME"
    $keys = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
            "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*"
    Get-ItemProperty $keys -ErrorAction SilentlyContinue |
        Where-Object DisplayName | Select-Object DisplayName, DisplayVersion, Publisher |
        Sort-Object DisplayName | Out-GridView -Title "Installed apps - $env:COMPUTERNAME"
} catch { Write-Warning "Could not open review windows: $($_.Exception.Message)" }

# PC name for the label printer
Write-Host "`nPC name: $env:COMPUTERNAME" -ForegroundColor Yellow

$r = Read-Host "Restart now? (y/N)"
if ($r -eq "y") { Restart-Computer -Force }
