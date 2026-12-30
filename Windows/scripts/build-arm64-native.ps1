# Builds Sukut's native part for Windows on ARM. The result cannot run on an x64 computer.
#   build-arm64-native.ps1 [-Targets ...] [-Jobs 6]
param([string[]]$Targets=@('SukutEngine','SukutVolumeGuard','SukutHost','SukutDesktopLauncher','SukutPortableLauncher'),[int]$Jobs=6,[string]$ArmCrt='',[string]$Clang='')
$ErrorActionPreference='Stop'
$Targets=$Targets -split ','
$windows=Split-Path -Parent $PSScriptRoot
$paths=Get-Content -LiteralPath (Join-Path $windows 'local.build.json') -Raw | ConvertFrom-Json
$msvc=(Get-ChildItem -LiteralPath "$($paths.visual_studio)/VC/Tools/MSVC" -Directory | Sort-Object Name | Select-Object -Last 1).FullName.Replace('\','/')
if(-not $Clang){$Clang=(Get-ChildItem -LiteralPath (Join-Path (Split-Path -Parent $windows) 'Android/build/toolchain/sdk/ndk') -Directory | Sort-Object Name | Select-Object -Last 1).FullName.Replace('\','/')+'/toolchains/llvm/prebuilt/windows-x86_64/bin'}
if(-not $ArmCrt){$ArmCrt="$($paths.dependencies)/toolchain/arm64/lib"}
$ninja="$($paths.visual_studio)/Common7/IDE/CommonExtensions/Microsoft/CMake/Ninja/ninja.exe"
foreach($file in "$Clang/clang-cl.exe",$ninja){if(-not (Test-Path -LiteralPath $file)){throw "Missing: $file"}}
$build="$windows/build/native-arm64".Replace('\','/'); $sources=$paths.dependency_sources
$configure=@('-S',$windows,'-B',$build,'-G','Ninja',"-DCMAKE_MAKE_PROGRAM=$ninja",'-DCMAKE_BUILD_TYPE=Release',"-DCMAKE_TOOLCHAIN_FILE=$windows/cmake/windows-arm64.cmake",
    "-DSUKUT_CLANG=$Clang","-DSUKUT_MSVC=$msvc","-DSUKUT_ARM_CRT=$ArmCrt",'-DCLEANWAVE_CPU_RUNTIME=Baseline','-DCMAKE_POLICY_DEFAULT_CMP0135=NEW',
    "-DCLEANWAVE_TENSORFLOW_SOURCE=$($paths.dependencies)/src/tensorflow-2.16.1","-DCLEANWAVE_KISSFFT_SOURCE=$($paths.dependencies)/src/kissfft-131.1.0",
    "-DCLEANWAVE_FXDIV_SOURCE=$($paths.dependencies)/src/FXdiv-63058eff77e11aa15bf531df5dd34395ec3017c8","-DPTHREADPOOL_SOURCE_DIR=$sources/pthreadpool-source",'-DFETCHCONTENT_FULLY_DISCONNECTED=ON',
    '-DCPUINFO_BUILD_TOOLS=OFF','-DCPUINFO_BUILD_UNIT_TESTS=OFF','-DCPUINFO_BUILD_MOCK_TESTS=OFF','-DCPUINFO_BUILD_BENCHMARKS=OFF','-DFLATBUFFERS_BUILD_FLATC=OFF','-DFLATBUFFERS_BUILD_TESTS=OFF','-DFLATBUFFERS_INSTALL=OFF')
foreach($entry in @{'ABSEIL-CPP'='abseil-cpp';'CPUINFO'='cpuinfo';'EIGEN'='eigen';'FARMHASH'='farmhash';'FFT2D'='fft2d';'FLATBUFFERS'='flatbuffers';'GEMMLOWP'='gemmlowp';'ML_DTYPES'='ml_dtypes';'RUY'='ruy'}.GetEnumerator()){
    $configure+=('-DFETCHCONTENT_SOURCE_DIR_'+$entry.Key+'='+$sources+'/'+$entry.Value)
}
$configure=$configure | ForEach-Object { $_.Replace('\','/') }
& $paths.cmake @configure
if($LASTEXITCODE -ne 0){throw 'ARM configuration failed'}
& $paths.cmake --build $build --parallel $Jobs --target @Targets
if($LASTEXITCODE -ne 0){throw 'ARM build failed'}
Write-Output "ARM build: $build/bin"
