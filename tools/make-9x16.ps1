param(
  [int]$From = 1,
  [int]$To = 26
)
$ErrorActionPreference = "Stop"
$dir = "<WORKSPACE>"
$src = Join-Path $dir "dsh-项目知识卡片.html"
$tpl = Join-Path $dir "tools\card-9x16-template.html"
$page = Join-Path $dir "tools\card-9x16.html"
$outDir = Join-Path $dir "dsh-cards-9x16"
if(-not (Test-Path -LiteralPath $outDir)){ New-Item -ItemType Directory -Path $outDir | Out-Null }

# 1) 从原页面抽取卡片数据（g/t/lead/pts/ev）
$raw = Get-Content -LiteralPath $src -Raw -Encoding UTF8
$s = $raw.IndexOf("CARDS = [")
$data = $null
if($s -ge 0){
  $s = $s + "CARDS = ".Length
  $e = $raw.IndexOf("`n];", $s)
  if($e -lt 0){ $e = $raw.IndexOf("];", $s) }
  $data = $raw.Substring($s, $e - $s + 3).Trim()
}
if(-not $data -or $data.Length -lt 200){ throw "抽取 CARDS 失败" }

# 2) 生成单卡页
$html = Get-Content -LiteralPath $tpl -Raw -Encoding UTF8
if($html -notmatch [regex]::Escape("/*__DATA__*/")){ throw "模板占位符缺失" }
$html = $html.Replace("/*__DATA__*/", $data)
[IO.File]::WriteAllText($page, $html, (New-Object Text.UTF8Encoding($false)))
"页面已生成：$page（$([math]::Round((Get-Item -LiteralPath $page).Length/1KB,1)) KB）"

# 3) 逐卡截图
$chrome = "C:\Program Files\Google\Chrome\Application\chrome.exe"
$uri = ([uri]("file:///" + $page.Replace('\','/'))).AbsoluteUri
$ok = 0; $fail = @()
for($i = $From; $i -le $To; $i++){
  if($i -eq 0){ $name = "00-封面.png" } else { $name = ("{0:d2}.png" -f $i) }
  $out = Join-Path $outDir $name
  & $chrome --headless=new --disable-gpu --no-sandbox --hide-scrollbars --force-device-scale-factor=1 --window-size=1080,1920 --virtual-time-budget=6000 --screenshot="$out" "$uri#$i" 2>$null | Out-Null
  Start-Sleep -Milliseconds 300
  if((Test-Path -LiteralPath $out) -and (Get-Item -LiteralPath $out).Length -gt 20000){ $ok++ } else { $fail += $i }
}
"截图完成：成功 $ok 张；失败：$($fail -join ',')"