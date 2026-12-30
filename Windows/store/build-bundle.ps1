# Joins the x64 and the ARM package into the one file that Partner Center takes. Windows installs the fitting half.
# Run prepare-store.ps1 -Build for both architectures first. Nothing is uploaded or signed.
#   build-bundle.ps1 -PackageVersion 0.6.2.0 -KitDirectory <kit>
param([Parameter(Mandatory)][string]$PackageVersion,[Parameter(Mandatory)][string]$KitDirectory)
$ErrorActionPreference='Stop'
$windows=Split-Path -Parent $PSScriptRoot
$paths=Get-Content -LiteralPath (Join-Path $windows 'local.build.json') -Raw | ConvertFrom-Json
$tool=Get-ChildItem -LiteralPath (Join-Path $paths.dependencies 'nuget-sukut\microsoft.windows.sdk.buildtools') -Recurse -Filter makeappx.exe | Where-Object {$_.Directory.Name -eq 'x64'} | Select-Object -Last 1
if(-not $tool){throw 'makeappx.exe is missing.'}
$work=Join-Path $windows ('build\store-bundle-'+$PackageVersion)
if(Test-Path -LiteralPath $work){throw ('Already there, remove it first: '+$work)}
$inside=(New-Item -ItemType Directory -Force -Path (Join-Path $work 'packages')).FullName
Add-Type -AssemblyName System.IO.Compression.FileSystem
function Read-Identity([string]$file,[string]$entry){
    $zip=[IO.Compression.ZipFile]::OpenRead($file)
    try{$reader=[IO.StreamReader]::new($zip.GetEntry($entry).Open()); try{return [xml]$reader.ReadToEnd()}finally{$reader.Dispose()}}finally{$zip.Dispose()}
}
$first=$null
foreach($part in @(@('x64',''),@('arm64','-arm64'))){
    $package=Join-Path $windows ('build\store-output-'+$PackageVersion+$part[1]+'\Sukut-'+$PackageVersion+'-'+$part[0]+'-Store.msix')
    if(-not (Test-Path -LiteralPath $package)){throw ('Missing package: '+$package)}
    $identity=(Read-Identity $package 'AppxManifest.xml').Package.Identity
    if($identity.ProcessorArchitecture -ne $part[0] -or $identity.Version -ne $PackageVersion){throw ('Wrong package: '+$package)}
    if($first -and ($identity.Name -ne $first.Name -or $identity.Publisher -ne $first.Publisher)){throw 'The two packages belong to different apps.'}
    $first=$identity
    Copy-Item -LiteralPath $package -Destination $inside
}
$bundle=Join-Path $work ('Sukut_'+$PackageVersion+'_x64_arm64.msixbundle')
& $tool.FullName bundle /d $inside /p $bundle /bv $PackageVersion /o | Out-Null
if($LASTEXITCODE -ne 0){throw 'The bundle could not be made.'}
$parts=@((Read-Identity $bundle 'AppxMetadata/AppxBundleManifest.xml').Bundle.Packages.Package | Where-Object {$_.Type -eq 'application'} | ForEach-Object {$_.Architecture} | Sort-Object)
if(($parts -join ',') -ne 'arm64,x64'){throw ('Unexpected parts: '+($parts -join ','))}
$kit=(New-Item -ItemType Directory -Force -Path (Join-Path $KitDirectory 'packages')).FullName
$upload=Join-Path $kit ('Sukut_'+$PackageVersion+'_x64_arm64.msixupload')
if(Test-Path -LiteralPath $upload){throw ('Already there: '+$upload)}
$zip=[IO.Compression.ZipFile]::Open($upload,'Create')
try{[void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip,$bundle,(Split-Path -Leaf $bundle),'NoCompression')}finally{$zip.Dispose()}
Write-Output ('Partner Center upload: '+$upload)
