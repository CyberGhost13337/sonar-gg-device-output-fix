# Sonar GG Device Output Fix

Choose Gaming, Chat, Media, or Aux as the Windows playback output for SteelSeries Sonar Classic. Sonar reads the choice when it starts. You can also set the Media shortcut increment from 1 to 20 percentage points.

## Compatibility

Tested against **SteelSeries GG 124.0.0.0** and **Sonar 1.107.0.0** on Windows. The installer checks the exact original file hashes before replacing them. It builds the two patched files from your local GG installation and keeps the originals in the settings folder.

The mixer checks for a valid Sonar playback default and also checks the communications and microphone defaults. With this patch, its playback check accepts any of the four Classic outputs.

## Screenshots

### GG mixer warning

The original mixer can show this warning when Media is the Windows playback default.

![GG Sonar mixer showing the default audio devices warning](docs/gg-mixer-warning.png)

### Sonar Output Settings

Select a Sonar output and set how much each Media volume shortcut changes the volume.

![Sonar Output Settings with Media selected and a two-point shortcut increment](docs/sonar-output-settings.png)

## Install

1. Start SteelSeries GG and enable Sonar in Classic mode.
2. Open PowerShell 7. Download dnlib 4.5.0 and extract the package. The DLL is under lib/netstandard2.0. [dnlib 4.5.0 on NuGet](https://www.nuget.org/packages/dnlib/4.5.0)
3. From the extracted release or repository folder, run the following command with the path to your extracted DLL. Windows asks for administrator approval when Sonar and the GG window are restarted.

~~~powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1 -DnlibPath "C:\path\to\dnlib.dll"
~~~

4. Open **Sonar Output Settings** from Start. Choose an output, set the Media shortcut increment, and select **Apply**. The defaults are Media and 2 points.

## Shortcuts

In GG, open **Sonar > Mixer > Media** and assign keys for volume up, volume down, and mute.

The custom increment applies to Sonar's native Media volume shortcuts in Classic mode. Windows volume keys control the active Windows default. Sonar Mic is an input, and Stream mode has its own routing.

## After a GG update

If a GG update restores the original files from the supported build, rerun the installation command. The settings window reports when its Sonar DLL patch is inactive. The settings folder at **%LOCALAPPDATA%\SonarOutputSettings** retains your choices and backups.

If the installer reports a different build, wait for a patch that supports it. You can select Media under **Windows Settings > System > Sound > Output** for the current session.

## Restore GG

Run this command from the repository folder. It restores the verified originals for the supported build. Newer GG files stay in place.

~~~powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\Restore.ps1
~~~
