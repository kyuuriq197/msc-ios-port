param(
    [string]$GameRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path,
    [switch]$Json
)

$ErrorActionPreference = 'Stop'
$managedRoot = Join-Path $GameRoot 'mysummercar_Data\Managed'
if (-not (Test-Path -LiteralPath $managedRoot -PathType Container)) {
    throw "Managed directory not found: $managedRoot"
}

$loaded = @()
$loadFailures = @()
foreach ($file in Get-ChildItem -LiteralPath $managedRoot -Filter '*.dll' -File | Sort-Object Name) {
    try {
        $loaded += [System.Reflection.Assembly]::ReflectionOnlyLoadFrom($file.FullName)
    }
    catch {
        $loadFailures += [pscustomobject]@{
            path = $file.Name
            error = $_.Exception.GetBaseException().Message
        }
    }
}

$results = @()
foreach ($assembly in $loaded) {
    $typeScanComplete = $true
    $typeLoadErrors = @()
    try {
        $types = $assembly.GetTypes()
    }
    catch [System.Reflection.ReflectionTypeLoadException] {
        $typeScanComplete = $false
        $types = @($_.Exception.Types | Where-Object { $null -ne $_ })
        $typeLoadErrors = @(
            $_.Exception.LoaderExceptions |
                Where-Object { $null -ne $_ } |
                ForEach-Object { $_.GetBaseException().Message } |
                Sort-Object -Unique
        )
    }

    $nativeImports = @()
    foreach ($type in $types) {
        try {
            $methods = $type.GetMethods(
                [System.Reflection.BindingFlags]'Public,NonPublic,Instance,Static,DeclaredOnly'
            )
            foreach ($method in $methods) {
                if (($method.Attributes -band [System.Reflection.MethodAttributes]::PinvokeImpl) -eq 0) {
                    continue
                }
                $attribute = $method.GetCustomAttributesData() |
                    Where-Object { $_.AttributeType.FullName -eq 'System.Runtime.InteropServices.DllImportAttribute' } |
                    Select-Object -First 1
                $module = if ($attribute) { [string]$attribute.ConstructorArguments[0].Value } else { '(unresolved)' }
                $nativeImports += [pscustomobject]@{
                    module = $module
                    type = $type.FullName
                    method = $method.Name
                }
            }
        }
        catch {
            $typeScanComplete = $false
            $typeLoadErrors += $_.Exception.GetBaseException().Message
        }
    }

    $references = @(
        $assembly.GetReferencedAssemblies() |
            Sort-Object Name |
            ForEach-Object { [pscustomobject]@{ name = $_.Name; version = $_.Version.ToString() } }
    )
    $typeNames = @(
        $types |
            Where-Object { $null -ne $_ } |
            ForEach-Object { $_.FullName } |
            Sort-Object -Unique
    )
    $importsByModule = @(
        $nativeImports |
            Group-Object module |
            Sort-Object Name |
            ForEach-Object { [pscustomobject]@{ module = $_.Name; methods = $_.Count } }
    )
    $gameplayApi = @()
    if ($assembly.GetName().Name -eq 'Assembly-CSharp') {
        $gameplayTypes = @(
            'CarController', 'CarDynamics', 'Drivetrain', 'FuelTank', 'MobileCarController',
            'Repair', 'UniqueSaveManager', 'Wheel'
        )
        foreach ($type in $types | Where-Object { $gameplayTypes -contains $_.Name }) {
            $methods = @(
                $type.GetMethods(
                    [System.Reflection.BindingFlags]'Public,NonPublic,Instance,Static,DeclaredOnly'
                ) |
                    Sort-Object Name |
                    ForEach-Object {
                        [pscustomobject]@{
                            name = $_.Name
                            returnType = $_.ReturnType.FullName
                            parameters = @(
                                $_.GetParameters() |
                                    ForEach-Object {
                                        [pscustomobject]@{
                                            name = $_.Name
                                            type = $_.ParameterType.FullName
                                        }
                                    }
                            )
                        }
                    }
            )
            $gameplayApi += [pscustomobject]@{
                fullName = $type.FullName
                baseType = if ($type.BaseType) { $type.BaseType.FullName } else { $null }
                methods = $methods
            }
        }
    }
    $results += [pscustomobject]@{
        name = $assembly.GetName().Name
        version = $assembly.GetName().Version.ToString()
        references = $references
        typeCount = $typeNames.Count
        typeNames = $typeNames
        gameplayApi = $gameplayApi
        nativeImportCount = $nativeImports.Count
        nativeImports = $importsByModule
        nativeImportMethods = $nativeImports
        typeScanComplete = $typeScanComplete
        typeLoadErrors = @($typeLoadErrors | Sort-Object -Unique)
    }
}

$report = [pscustomobject]@{
    managedDirectory = $managedRoot
    assemblies = $results
    loadFailures = $loadFailures
}

if ($Json) {
    $report | ConvertTo-Json -Depth 8
    return
}

Write-Output "Managed directory: $managedRoot"
foreach ($assembly in $results) {
    Write-Output ("{0} {1}: P/Invoke methods={2}; type scan complete={3}" -f
        $assembly.name, $assembly.version, $assembly.nativeImportCount, $assembly.typeScanComplete)
    foreach ($import in $assembly.nativeImports) {
        Write-Output ("  {0}: {1}" -f $import.module, $import.methods)
    }
    if ($assembly.typeLoadErrors.Count -gt 0) {
        Write-Output ("  Type metadata warnings: {0}" -f ($assembly.typeLoadErrors -join '; '))
    }
}
foreach ($failure in $loadFailures) {
    Write-Output ("LOAD FAILED {0}: {1}" -f $failure.path, $failure.error)
}
