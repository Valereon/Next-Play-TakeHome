$ErrorActionPreference = "Stop"

$envPath = Join-Path $PSScriptRoot ".env.local"
$configPath = Join-Path $PSScriptRoot "supabase-config.js"

if (-not (Test-Path -LiteralPath $envPath)) {
  throw "Missing .env.local. Create it with NEXT_PUBLIC_SUPABASE_URL and NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY."
}

$variables = @{}
foreach ($line in Get-Content -LiteralPath $envPath) {
  if ($line -match '^\s*(NEXT_PUBLIC_SUPABASE_URL|NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY)\s*=\s*(.*?)\s*$') {
    $name = $matches[1]
    $value = $matches[2]
    if ($value.Length -ge 2 -and
        (($value.StartsWith('"') -and $value.EndsWith('"')) -or
         ($value.StartsWith("'") -and $value.EndsWith("'")))) {
      $value = $value.Substring(1, $value.Length - 2)
    }
    $variables[$name] = $value
  }
}

$url = $variables["NEXT_PUBLIC_SUPABASE_URL"]
$publishableKey = $variables["NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY"]
if ([string]::IsNullOrWhiteSpace($url) -or [string]::IsNullOrWhiteSpace($publishableKey)) {
  throw ".env.local must define non-empty NEXT_PUBLIC_SUPABASE_URL and NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY values."
}

$urlJson = ConvertTo-Json -InputObject $url -Compress
$keyJson = ConvertTo-Json -InputObject $publishableKey -Compress
$config = "window.SUPABASE_CONFIG = { url: $urlJson, anonKey: $keyJson };"
Set-Content -LiteralPath $configPath -Value $config -Encoding UTF8
Write-Output "Generated supabase-config.js (ignored by Git)."
