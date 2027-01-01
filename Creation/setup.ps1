
$ErrorActionPreference = "Stop"

$solutionName = "MySchool"
$framework = "net10.0"
$services = @("StudentService", "CourseService")

# Execute .NET commands and stop on failure
function Invoke-Dotnet {
    & dotnet @args

    if ($LASTEXITCODE -ne 0) {
        throw "dotnet command failed: $args"
    }
}

# Install latest stable compatible NuGet package
function Add-Package {
    param(
        [string]$Project,
        [string]$Package,
        [string]$MajorVersion = ""
    )

    $packageId = $Package.ToLowerInvariant()
    $url = "https://api.nuget.org/v3-flatcontainer/$packageId/index.json"

    $versions = (Invoke-RestMethod -Uri $url).versions |
    Where-Object { $_ -match '^\d+\.\d+\.\d+$' }

    if ($MajorVersion) {
        $versions = $versions |
        Where-Object { $_ -like "$MajorVersion.*" }
    }

    $version = $versions |
    Sort-Object { [version]$_ } -Descending |
    Select-Object -First 1

    if (-not $version) {
        throw "No matching version found for $Package"
    }

    Invoke-Dotnet add $Project package $Package `
        --version $version --no-restore
}

# ==========================================
# 1. Validate .NET 10 SDK
# ==========================================

$sdk = dotnet --list-sdks |
ForEach-Object { ($_ -split ' ')[0] } |
Where-Object { $_ -match '^10\.\d+\.\d+$' } |
Sort-Object { [version]$_ } -Descending |
Select-Object -First 1

if (-not $sdk) {
    throw ".NET 10 SDK is not installed."
}

# ==========================================
# 2. Create root solution
# ==========================================

New-Item -ItemType Directory -Path $solutionName
Set-Location $solutionName

Invoke-Dotnet new globaljson `
    --sdk-version $sdk `
    --roll-forward latestFeature

Invoke-Dotnet new sln -n $solutionName --format sln

Invoke-Dotnet new gitignore
Invoke-Dotnet new tool-manifest

New-Item -ItemType Directory -Path "src"

$rootSolution = "$solutionName.sln"

# ==========================================
# 3. Create microservices
# ==========================================

foreach ($service in $services) {

    Write-Host "`nCreating $service..." -ForegroundColor Cyan

    $servicePath = "src/$service"
    $serviceSolution = "$servicePath/$service.sln"

    New-Item -ItemType Directory -Path $servicePath

    Invoke-Dotnet new sln `
        -n $service `
        -o $servicePath `
        --format sln

    # Project names and templates
    $projects = [ordered]@{
        Controller       = "webapi"
        Application      = "classlib"
        Domain           = "classlib"
        Infrastructure   = "classlib"
        Contracts        = "classlib"
        UnitTests        = "xunit"
        IntegrationTests = "xunit"
    }

    $paths = @{}

    # ======================================
    # 4. Create projects
    # ======================================

    foreach ($layer in $projects.Keys) {

        $projectName = "$service.$layer"
        $projectPath = "$servicePath/$projectName"
        $template = $projects[$layer]

        $arguments = @(
            "new", $template,
            "-n", $projectName,
            "-o", $projectPath,
            "-f", $framework,
            "--no-restore"
        )

        if ($layer -eq "Controller") {
            $arguments += "--use-controllers"
        }

        Invoke-Dotnet @arguments

        $csproj = "$projectPath/$projectName.csproj"
        $paths[$layer] = $csproj

        # Add to service solution
        Invoke-Dotnet sln $serviceSolution add $csproj

        # Add to root solution
        Invoke-Dotnet sln $rootSolution add $csproj

        # Remove default Class1.cs
        $defaultClass = "$projectPath/Class1.cs"

        if (Test-Path $defaultClass) {
            Remove-Item $defaultClass
        }
    }

    # ======================================
    # 5. Configure project references
    # ======================================

    # Controller
    Invoke-Dotnet add $paths.Controller reference `
        $paths.Application `
        $paths.Infrastructure `
        $paths.Contracts

    # Application
    Invoke-Dotnet add $paths.Application reference `
        $paths.Domain `
        $paths.Contracts

    # Infrastructure
    Invoke-Dotnet add $paths.Infrastructure reference `
        $paths.Application `
        $paths.Domain

    # Unit tests
    Invoke-Dotnet add $paths.UnitTests reference `
        $paths.Domain `
        $paths.Application

    # Integration tests
    Invoke-Dotnet add $paths.IntegrationTests reference `
        $paths.Controller `
        $paths.Infrastructure `
        $paths.Contracts

    # ======================================
    # 6. Install Controller packages
    # ======================================

    Add-Package $paths.Controller `
        "Microsoft.AspNetCore.Authentication.JwtBearer" "10"

    Add-Package $paths.Controller `
        "Microsoft.EntityFrameworkCore.Design" "10"

    Add-Package $paths.Controller `
        "Swashbuckle.AspNetCore"

    # ======================================
    # 7. Install Application packages
    # ======================================

    Add-Package $paths.Application `
        "FluentValidation"

    Add-Package $paths.Application `
        "FluentValidation.DependencyInjectionExtensions"

    Add-Package $paths.Application `
        "Microsoft.Extensions.DependencyInjection.Abstractions" "10"

    # ======================================
    # 8. Install Infrastructure packages
    # ======================================

    Add-Package $paths.Infrastructure `
        "Microsoft.EntityFrameworkCore" "10"

    Add-Package $paths.Infrastructure `
        "Microsoft.EntityFrameworkCore.SqlServer" "10"

    Add-Package $paths.Infrastructure `
        "Microsoft.EntityFrameworkCore.Design" "10"

    Add-Package $paths.Infrastructure `
        "Microsoft.Extensions.Configuration.Abstractions" "10"

    Add-Package $paths.Infrastructure `
        "Microsoft.Extensions.DependencyInjection.Abstractions" "10"

    # ======================================
    # 9. Install testing packages
    # ======================================

    Add-Package $paths.UnitTests "NSubstitute"

    Add-Package $paths.IntegrationTests `
        "Microsoft.AspNetCore.Mvc.Testing" "10"

    Add-Package $paths.IntegrationTests `
        "Testcontainers.MsSql"

    # ======================================
    # 10. Create architectural folders
    # ======================================

    $folders = @{
        Controller       = @(
            "Controllers",
            "Middleware",
            "Extensions",
            "Filters"
        )

        Application      = @(
            "Interfaces",
            "Features",
            "Behaviors",
            "Validators",
            "Mappings",
            "Exceptions"
        )

        Domain           = @(
            "Entities",
            "ValueObjects",
            "Events",
            "Enums",
            "Exceptions",
            "Common"
        )

        Infrastructure   = @(
            "Persistence",
            "Persistence/Configurations",
            "Persistence/Migrations",
            "Repositories",
            "Services",
            "Extensions"
        )

        Contracts        = @(
            "Requests",
            "Responses",
            "Events"
        )

        UnitTests        = @(
            "Domain",
            "Application"
        )

        IntegrationTests = @(
            "Controllers",
            "Persistence",
            "Fixtures"
        )
    }

    foreach ($layer in $folders.Keys) {

        foreach ($folder in $folders[$layer]) {

            $path = "$servicePath/$service.$layer/$folder"

            New-Item -ItemType Directory `
                -Path $path -Force | Out-Null
        }
    }

    # ======================================
    # 11. Configure SQL Server user secrets
    # ======================================

    Invoke-Dotnet user-secrets init `
        --project $paths.Controller

    $databaseName = "${service}Db"

    $connectionString = "Server=localhost;Database=$databaseName;Integrated Security=True;TrustServerCertificate=True;"

    Invoke-Dotnet user-secrets set `
        "ConnectionStrings:DefaultConnection" `
        $connectionString `
        --project $paths.Controller

    Write-Host "$service created." -ForegroundColor Green
}

# ==========================================
# 12. Install EF Core CLI as a local tool
# ==========================================

$efVersions = (
    Invoke-RestMethod `
        -Uri "https://api.nuget.org/v3-flatcontainer/dotnet-ef/index.json"
).versions

$efVersion = $efVersions |
Where-Object { $_ -match '^10\.\d+\.\d+$' } |
Sort-Object { [version]$_ } -Descending |
Select-Object -First 1

Invoke-Dotnet tool install dotnet-ef --version $efVersion

# ==========================================
# 13. Initialize Git
# ==========================================

git init

# ==========================================
# 14. Restore, build and test
# ==========================================

Invoke-Dotnet restore $rootSolution

Invoke-Dotnet build $rootSolution --no-restore

Invoke-Dotnet test $rootSolution --no-build

Write-Host "`nMySchool created successfully!" `
    -ForegroundColor Green

tree /F
