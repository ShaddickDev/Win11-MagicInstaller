$ErrorActionPreference='Stop'
$t="$env:TEMP\shot"; $b="$t\bin"; ni -it d -f $b,"$t\x","$t\g\sources" | out-null
& "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo "/out:$t\fake.exe" scripts\FakeWinPE.cs
foreach($n in 'reg','dism','diskpart','format','bcdboot','ping','fsutil','drvload','wpeutil'){cp "$t\fake.exe" "$b\$n.exe"}
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
foreach($v in 'old','new'){
 git show 19865a2:app/autowipe.cmd > $null
 if($v -eq 'old'){ cmd /c "git show 19865a2:app/autowipe.cmd > $t\g\o.cmd"; $s=[IO.File]::ReadAllText("$t\g\o.cmd") -replace "`r?`n","`r`n"; [IO.File]::WriteAllText("$t\g\autowipe.cmd",$s) } else { cp app\autowipe.cmd "$t\g\autowipe.cmd" -Force }
 cp app\autoinstall.exe "$t\g\"; sc "$t\g\target.txt" 'MODE=AUTO_NVME' -Encoding ascii; sc "$t\g\sources\install.wim" x; sc "$t\g\autounattend.xml" '<x/>'
 del "$t\x\*" -Recurse; subst X: "$t\x"; subst G: "$t\g"
 if($v -eq 'new'){ sc "$t\partitioned" '' }
 $env:FAKE = $(if($v -eq 'old'){'blank'}else{'readonly'}); $env:FAKE_ROOT=$t; $env:Path="$b;$env:SystemRoot\System32"
 pushd $b; $p=Start-Process G:\autoinstall.exe -PassThru
 for($i=0;$i -lt 45;$i++){ sleep 1; if((Test-Path X:\aw-status.txt) -and (sls -q '^FAIL' X:\aw-status.txt)){break} }
 sleep 5; popd
 $r=[Windows.Forms.Screen]::PrimaryScreen.Bounds; $m=New-Object Drawing.Bitmap $r.Width,$r.Height; $g=[Drawing.Graphics]::FromImage($m); $g.CopyFromScreen(0,0,0,0,$m.Size); $m.Save("$env:GITHUB_WORKSPACE\shot-$v.png")
 $q=New-Object Drawing.Bitmap $m,([int]($m.Width)),([int]($m.Height)); $ms=New-Object IO.MemoryStream; $q.Save($ms,[Drawing.Imaging.ImageFormat]::Jpeg); $z=[Convert]::ToBase64String($ms.ToArray()); "SIZE $($m.Width)x$($m.Height)"; for($i=0;$i -lt $z.Length;$i+=4000){"B64$v "+$z.Substring($i,[Math]::Min(4000,$z.Length-$i))}
 "== $v"; type X:\aw-status.txt; Get-Content X:\autowipe.log -Tail 6; if($v -eq 'new'){type G:\autowipe-error.txt}
 $env:Path="$env:SystemRoot\System32;C:\Program Files\Git\cmd"
 del "$t\letter*","$t\partitioned","$t\*.count" -ErrorAction SilentlyContinue
 taskkill /t /f /pid $p.Id; sleep 2; foreach($d in 'S','W','G','X'){ if(Test-Path "${d}:\"){subst "${d}:" /d} }
}
"== old script directly"
