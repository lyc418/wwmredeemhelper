param([string]$Output = (Join-Path (Split-Path -Parent $PSScriptRoot) 'wwmredeemhelper.exe'))

$ErrorActionPreference = 'Stop'
$csc = Join-Path ([Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()) 'csc.exe'
$automation = [PSObject].Assembly.Location
$Output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)
$work = Join-Path ([IO.Path]::GetTempPath()) ('wwm-build-' + [Guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory -Path $work)

$hostSource = @'
using System;
using System.IO;
using System.Management.Automation;
using System.Management.Automation.Runspaces;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Windows.Forms;

[assembly: AssemblyTitle("wwmredeemhelper")]
[assembly: AssemblyProduct("wwmredeemhelper")]
[assembly: AssemblyVersion("1.0.0.0")]

namespace Wwm {
    static class Program {
        static Stream Resource(string name) {
            return Assembly.GetExecutingAssembly().GetManifestResourceStream(name);
        }

        static void ExtractSeed(string path) {
            using (Stream input = Resource("seed"))
            using (FileStream output = File.Create(path)) input.CopyTo(output);
        }

        [STAThread]
        static int Main() {
            string seed = Path.Combine(Path.GetTempPath(),"wwm-seed-" + Guid.NewGuid().ToString("N") + ".txt");
            try {
                ExtractSeed(seed);
                Environment.SetEnvironmentVariable("PSExecutionPolicyPreference","Bypass");
                Environment.SetEnvironmentVariable("PSModulePath",Path.Combine(
                    Environment.SystemDirectory,@"WindowsPowerShell\v1.0\Modules"));
                string script;
                using (StreamReader reader = new StreamReader(Resource("script"),Encoding.UTF8)) script = reader.ReadToEnd();
                using (Runspace space = RunspaceFactory.CreateRunspace()) {
                    space.ApartmentState = ApartmentState.STA;
                    space.ThreadOptions = PSThreadOptions.UseCurrentThread;
                    space.Open();
                    Runspace.DefaultRunspace = space;
                    space.SessionStateProxy.SetVariable("WwmHome",Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location));
                    space.SessionStateProxy.SetVariable("WwmSeed",seed);
                    using (PowerShell shell = PowerShell.Create()) {
                        shell.Runspace = space;
                        shell.AddScript(script).Invoke();
                    }
                }
                return 0;
            } catch (Exception e) {
                MessageBox.Show(e.GetBaseException().Message,"wwmredeemhelper 無法啟動",MessageBoxButtons.OK,MessageBoxIcon.Error);
                return 1;
            } finally {
                try { File.Delete(seed); } catch (IOException) {} catch (UnauthorizedAccessException) {}
            }
        }
    }
}
'@

# The game runs as administrator, and Windows blocks input from a program with lower rights.
# No DPI declaration, because the script selects the DPI mode itself.
$manifest = @'
<?xml version="1.0" encoding="utf-8"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v3"><security><requestedPrivileges>
    <requestedExecutionLevel level="requireAdministrator" uiAccess="false"/>
  </requestedPrivileges></security></trustInfo>
  <compatibility xmlns="urn:schemas-microsoft-com:compatibility.v1"><application>
    <supportedOS Id="{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}"/>
  </application></compatibility>
</assembly>
'@

try {
    $script = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'wwmredeemhelper.ps1'),[Text.Encoding]::UTF8)
    $seedPath = "Join-Path `$PSScriptRoot 'data\active-seed.txt'"
    if (!$script.Contains($seedPath)) { throw '找不到內建清單的路徑設定，請更新 build-exe.ps1。' }
    $script = $script.Replace($seedPath,'$WwmSeed')
    [IO.File]::WriteAllText("$work\script.ps1",$script.Replace('$PSScriptRoot','$WwmHome'),[Text.Encoding]::UTF8)
    [IO.File]::WriteAllText("$work\Program.cs",$hostSource,[Text.Encoding]::UTF8)
    [IO.File]::WriteAllText("$work\app.manifest",$manifest,[Text.Encoding]::UTF8)
    $sources = @('Recognition.cs','GameWindow.cs','Batch.cs','ActiveCodes.cs') | ForEach-Object { Join-Path $PSScriptRoot $_ }
    & $csc /nologo /utf8output /optimize+ /target:winexe "/out:$work\app.exe" "/win32manifest:$work\app.manifest" `
        "/reference:$automation" /reference:System.Windows.Forms.dll /reference:System.Drawing.dll /reference:System.Web.Extensions.dll `
        "/resource:$work\script.ps1,script" "/resource:$(Join-Path $PSScriptRoot 'data\active-seed.txt'),seed" `
        "$work\Program.cs" $sources
    if ($LASTEXITCODE) { throw "編譯失敗，代碼 $LASTEXITCODE。" }
    Copy-Item -LiteralPath "$work\app.exe" -Destination $Output -Force
    Get-Item -LiteralPath $Output
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force
}
