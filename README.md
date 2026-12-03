# Sonar GG Device Output Fix

Choose Gaming, Chat, Media, or Aux as the Windows playback output for SteelSeries Sonar Classic. Sonar reads the choice when it starts. You can also set a shared volume shortcut step from 1 to 20 percentage points.

## Compatibility

Tested on Windows with **SteelSeries GG 124.0.0.0 / Sonar 1.107.0.0** and **GG 125.0.0.0 / Sonar 1.108.0.0**. The installer checks the exact original file hashes before replacing them. It builds the two patched files from your local GG installation and keeps the originals in the settings folder.

The mixer checks for a valid Sonar playback default and also checks the communications and microphone defaults. With this patch, its playback check accepts any of the four Classic outputs.

## Screenshots

### GG mixer warning

The original mixer can show this warning when Media is the Windows playback default.

![GG Sonar mixer showing the default audio devices warning](docs/gg-mixer-warning.png)

### Sonar Output Settings

Select a Sonar output and set a shared step for the Sonar volume shortcuts.

![Sonar Output Settings with Media selected and a two-point shortcut increment](docs/sonar-output-settings.png)

## Install

1. Start SteelSeries GG and enable Sonar in Classic mode.
2. Open PowerShell 7. Download dnlib 4.5.0 and extract the package. The DLL is under lib/netstandard2.0. [dnlib 4.5.0 on NuGet](https://www.nuget.org/packages/dnlib/4.5.0)
3. From the extracted release or repository folder, run the following command with the path to your extracted DLL. Windows asks for administrator approval when Sonar and the GG window are restarted.

~~~powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1 -DnlibPath "C:\path\to\dnlib.dll"
~~~

4. Open **Sonar Output Settings** from Start. Choose an output, set the volume shortcut step, and select **Apply**. The defaults are Media and 2 points.

## Shortcuts

In GG, open **Sonar > Mixer** and assign the volume shortcuts for the channels you use.

The same step applies to Master, Game, Chat, Media, Aux, and Mic, including the Stream and Monitor shortcuts. Windows volume keys use the Windows volume step.

## Update the patch

Close Sonar Output Settings and rerun the installation command from the updated project. Your saved output and volume step carry over.

## After a GG update

If a GG update restores the original files from the supported build, rerun the installation command. The settings window reports when its Sonar DLL patch is inactive. The settings folder at **%LOCALAPPDATA%\SonarOutputSettings** retains your choices and backups.

The patch keeps the original file modification times so a GG update can replace its files. If a GG update leaves a mismatched Sonar DLL or mixer archive, repair the installed GG version with its official installer before reapplying the patch.

## Restore GG

Run this command from the repository folder. It restores the verified originals for the supported build. Newer GG files stay in place.

~~~powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\Restore.ps1
~~~
