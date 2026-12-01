
using System;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Security.Cryptography;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Windows.Forms;

internal sealed class OutputSettingsForm : Form
{
    private readonly string directory = AppDomain.CurrentDomain.BaseDirectory;
    private readonly ComboBox output = new ComboBox();
    private readonly NumericUpDown step = new NumericUpDown();
    private readonly Label status = new Label();
    private readonly Button apply = new Button();

    internal OutputSettingsForm()
    {
        Text = "Sonar Output Settings";
        StartPosition = FormStartPosition.CenterScreen;
        ClientSize = new Size(450, 224);
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        MinimizeBox = false;
        AutoScaleMode = AutoScaleMode.Font;
        Font = new Font("Segoe UI", 10);

        var outputLabel = new Label { Text = "&Default Windows playback output", AutoSize = true, Location = new Point(20, 24), TabIndex = 0 };
        output.DropDownStyle = ComboBoxStyle.DropDownList;
        output.Items.AddRange(new object[] { "Gaming", "Chat", "Media", "Aux" });
        var savedOutput = Path.Combine(directory, "playback-output.txt");
        var defaultOutput = File.Exists(Path.Combine(directory, "use-media.flag")) ? "Media" : "Gaming";
        var selected = File.Exists(savedOutput) ? File.ReadAllText(savedOutput) : defaultOutput;
        output.SelectedIndex = output.Items.Contains(selected) ? output.Items.IndexOf(selected) : output.Items.IndexOf(defaultOutput);
        output.SetBounds(315, 20, 112, 30);
        output.TabIndex = 1;

        var stepLabel = new Label { Text = "&Volume shortcut step (percentage points)", AutoSize = true, Location = new Point(20, 70), TabIndex = 2 };
        step.Minimum = 1;
        step.Maximum = 20;
        step.SetBounds(315, 66, 112, 30);
        step.TabIndex = 3;
        int saved;
        var stepPath = Path.Combine(directory, "volume-step.txt");
        step.Value = File.Exists(stepPath) && int.TryParse(File.ReadAllText(stepPath), out saved) && saved >= 1 && saved <= 20 ? saved : 2;

        status.SetBounds(20, 110, 407, 55);
        apply.Text = "&Apply";
        apply.SetBounds(330, 171, 97, 32);
        apply.TabIndex = 4;
        apply.Click += Save;
        AcceptButton = apply;
        Controls.AddRange(new Control[] { outputLabel, output, stepLabel, step, status, apply });
        RefreshStatus(false);
    }

    private bool IsPatchActive()
    {
        var destination = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),
            @"SteelSeries\GG\apps\sonar\SoundStage.Services.dll");
        var metadata = File.ReadAllText(Path.Combine(directory, "patch-info.json"));
        var expected = Regex.Match(metadata, "\"PatchedHash\"\\s*:\\s*\"([A-Fa-f0-9]{64})\"").Groups[1].Value;
        if (expected.Length != 64 || !File.Exists(destination)) return false;
        using (var stream = File.OpenRead(destination))
        using (var sha = SHA256.Create())
        {
            var actual = BitConverter.ToString(sha.ComputeHash(stream)).Replace("-", "");
            return string.Equals(expected, actual, StringComparison.OrdinalIgnoreCase);
        }
    }

    private void RefreshStatus(bool saved)
    {
        status.Text = IsPatchActive()
            ? (saved ? "Settings saved." : "")
            : "The GG patch is inactive. See the installation guide.";
    }

    private async void Save(object sender, EventArgs args)
    {
        var choice = (string)output.SelectedItem;
        var points = step.Value.ToString(CultureInfo.InvariantCulture);
        apply.Enabled = false;
        output.Enabled = false;
        step.Enabled = false;
        UseWaitCursor = true;
        try
        {
            await Task.Run(() =>
            {
                var powershell = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),
                    @"PowerShell\7\pwsh.exe");
                var script = Path.Combine(directory, "Sonar-Output-Settings.ps1");
                var start = new ProcessStartInfo(powershell,
                    "-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"" + script +
                    "\" -Apply " + choice + " -Step " + points)
                {
                    CreateNoWindow = true,
                    UseShellExecute = false,
                    RedirectStandardError = true
                };
                using (var child = Process.Start(start))
                {
                    var error = child.StandardError.ReadToEnd();
                    child.WaitForExit();
                    if (child.ExitCode != 0)
                        throw new InvalidOperationException(string.IsNullOrWhiteSpace(error)
                            ? "The settings could not be applied."
                            : error.Trim());
                }
            });
            if (!IsDisposed) RefreshStatus(true);
        }
        catch (Exception error)
        {
            if (!IsDisposed) status.Text = error.Message;
        }
        finally
        {
            if (!IsDisposed)
            {
                UseWaitCursor = false;
                apply.Enabled = true;
                output.Enabled = true;
                step.Enabled = true;
            }
        }
    }

    [STAThread]
    private static void Main()
    {
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        try
        {
            using (var form = new OutputSettingsForm()) Application.Run(form);
        }
        catch (Exception error)
        {
            MessageBox.Show(error.Message, "Sonar Output Settings", MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
    }
}
