param(
    [string]$GameRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path,
    [string]$AssetRipperUrl = 'http://127.0.0.1:18515',
    [string]$GameObjectName = 'EngineFix',
    [string]$OutputPath
)

$ErrorActionPreference = 'Stop'
$gameDataPath = Join-Path $GameRoot 'mysummercar_Data'
$null = Invoke-WebRequest -Uri "$AssetRipperUrl/LoadFolder" -Method Post `
    -Body @{ path = $gameDataPath } -UseBasicParsing -TimeoutSec 120

$query = [uri]::EscapeDataString($GameObjectName)
$searchPage = Invoke-WebRequest -Uri "$AssetRipperUrl/Search/View?q=$query" `
    -UseBasicParsing -TimeoutSec 30
$assetPaths = @()
foreach ($row in [regex]::Matches($searchPage.Content, '<tr[^>]*>(.*?)</tr>')) {
    $rowHtml = $row.Groups[1].Value
    $text = [System.Net.WebUtility]::HtmlDecode(
        ($rowHtml -replace '<[^>]+>', ' ' -replace '\s+', ' ')
    ).Trim()
    if ($text -notmatch '\bGameObject\b') {
        continue
    }
    foreach ($link in [regex]::Matches($rowHtml, '<a[^>]+href="/Assets/View\?Path=([^"]+)"[^>]*>(.*?)</a>')) {
        $linkName = [System.Net.WebUtility]::HtmlDecode(
            ($link.Groups[2].Value -replace '<[^>]+>', '')
        ).Trim()
        if ($linkName -eq $GameObjectName) {
            $assetPaths += $link.Groups[1].Value
        }
    }
}

if ($assetPaths.Count -eq 0) {
    throw "No GameObject named '$GameObjectName' was found in the loaded game data."
}
if ($assetPaths.Count -gt 1) {
    throw "Found multiple GameObjects named '$GameObjectName'; select a unique name."
}

$gameObjectPath = $assetPaths[0]
$gameObject = Invoke-RestMethod -Uri "$AssetRipperUrl/Assets/Json?Path=$gameObjectPath" `
    -TimeoutSec 30
$pathJson = [uri]::UnescapeDataString($gameObjectPath)
$pathObject = ConvertFrom-Json $pathJson
$fsmReports = @()

foreach ($component in $gameObject.m_Components | Where-Object { $_.Key -eq 114 }) {
    $componentId = [long]$component.Value.m_PathID
    $componentPath = [pscustomobject]@{
        C = $pathObject.C
        D = $componentId
    } | ConvertTo-Json -Compress -Depth 10
    $encodedPath = [uri]::EscapeDataString($componentPath)
    $behaviour = Invoke-RestMethod `
        -Uri "$AssetRipperUrl/Assets/Json?Path=$encodedPath" -TimeoutSec 30
    $fsm = $behaviour.m_Structure.fsm
    if (-not $fsm) {
        continue
    }

    $states = @(
        foreach ($state in $fsm.states) {
            [pscustomobject]@{
                name = $state.name
                actions = @($state.actionData.actionNames)
                transitions = @(
                    foreach ($transition in $state.transitions) {
                        [pscustomobject]@{
                            event = $transition.fsmEvent.name
                            toState = $transition.toState
                        }
                    }
                )
            }
        }
    )
    $fsmReports += [pscustomobject]@{
        componentPathId = $componentId
        scriptPathId = $behaviour.m_Script.m_PathID
        fsmName = $fsm.name
        startState = $fsm.startState
        stateCount = $states.Count
        transitionCount = @($states.transitions | ForEach-Object { $_ }).Count
        actionCount = @($states.actions | ForEach-Object { $_ }).Count
        states = $states
    }
}

if ($fsmReports.Count -eq 0) {
    throw "No PlayMaker FSM component was found on '$GameObjectName'."
}

$report = [pscustomobject]@{
    gameObject = $GameObjectName
    unityVersion = '5.0.0f4'
    fsmCount = $fsmReports.Count
    stateCount = ($fsmReports | Measure-Object stateCount -Sum).Sum
    transitionCount = ($fsmReports | Measure-Object transitionCount -Sum).Sum
    actionCount = ($fsmReports | Measure-Object actionCount -Sum).Sum
    fsms = $fsmReports
}

if ($OutputPath) {
    if ([System.IO.Path]::IsPathRooted($OutputPath)) {
        $resolvedOutput = [System.IO.Path]::GetFullPath($OutputPath)
    }
    else {
        $projectRoot = Split-Path -Parent $PSScriptRoot
        $resolvedOutput = [System.IO.Path]::GetFullPath(
            (Join-Path $projectRoot $OutputPath)
        )
    }
    $outputDirectory = [System.IO.Path]::GetDirectoryName($resolvedOutput)
    $null = [System.IO.Directory]::CreateDirectory($outputDirectory)
    $json = $report | ConvertTo-Json -Depth 20
    [System.IO.File]::WriteAllText(
        $resolvedOutput,
        $json,
        (New-Object System.Text.UTF8Encoding($false))
    )
    Write-Output "Wrote $resolvedOutput"
}
else {
    $report | ConvertTo-Json -Depth 20
}
