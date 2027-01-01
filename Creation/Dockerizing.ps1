
$ErrorActionPreference = "Stop"

$services = @("StudentService", "CourseService")

# ==========================================
# 1. Generate Dockerfile for each service
# ==========================================

foreach ($service in $services) {

    $dockerfile = @"
# Runtime image
FROM mcr.microsoft.com/dotnet/aspnet:10.0 AS base

WORKDIR /app

EXPOSE 8080

ENV ASPNETCORE_HTTP_PORTS=8080

USER app

# Build image
FROM mcr.microsoft.com/dotnet/sdk:10.0 AS build

ARG BUILD_CONFIGURATION=Release

WORKDIR /src

# Copy project files
COPY ["src/$service/$service.Controller/$service.Controller.csproj", "src/$service/$service.Controller/"]

COPY ["src/$service/$service.Application/$service.Application.csproj", "src/$service/$service.Application/"]

COPY ["src/$service/$service.Domain/$service.Domain.csproj", "src/$service/$service.Domain/"]

COPY ["src/$service/$service.Infrastructure/$service.Infrastructure.csproj", "src/$service/$service.Infrastructure/"]

COPY ["src/$service/$service.Contracts/$service.Contracts.csproj", "src/$service/$service.Contracts/"]

# Restore dependencies
RUN dotnet restore "src/$service/$service.Controller/$service.Controller.csproj"

# Copy source code
COPY . .

WORKDIR "/src/src/$service/$service.Controller"

# Publish application
FROM build AS publish

RUN dotnet publish "$service.Controller.csproj" -c `$BUILD_CONFIGURATION -o /app/publish /p:UseAppHost=false --no-restore

# Final runtime image
FROM base AS final

WORKDIR /app

COPY --from=publish /app/publish .

ENTRYPOINT ["dotnet", "$service.Controller.dll"]
"@

    Set-Content `
        -Path "src/$service/Dockerfile" `
        -Value $dockerfile `
        -Encoding utf8

    Write-Host "Dockerfile created for $service" `
        -ForegroundColor Green
}

# ==========================================
# 2. Generate .dockerignore
# ==========================================

@'
**/bin/
**/obj/
**/.vs/
**/.vscode/
**/TestResults/
**/*.user
**/*.suo
**/.env
**/.env.*
.git/
.gitignore
.env
.env.*
README.md
'@ | Set-Content ".dockerignore" -Encoding utf8

# ==========================================
# 3. Generate Docker Compose
# ==========================================

@'
services:

  studentservice:
    image: myschool/studentservice:dev
    build:
      context: .
      dockerfile: src/StudentService/Dockerfile
    ports:
      - "5001:8080"
    environment:
      ASPNETCORE_ENVIRONMENT: Development
      ASPNETCORE_HTTP_PORTS: 8080
      ConnectionStrings__DefaultConnection: "Server=sqlserver,1433;Database=StudentServiceDb;User Id=sa;Password=${SQL_PASSWORD};TrustServerCertificate=True;"
    depends_on:
      sqlserver:
        condition: service_healthy
    networks:
      - myschool-network

  courseservice:
    image: myschool/courseservice:dev
    build:
      context: .
      dockerfile: src/CourseService/Dockerfile
    ports:
      - "5002:8080"
    environment:
      ASPNETCORE_ENVIRONMENT: Development
      ASPNETCORE_HTTP_PORTS: 8080
      ConnectionStrings__DefaultConnection: "Server=sqlserver,1433;Database=CourseServiceDb;User Id=sa;Password=${SQL_PASSWORD};TrustServerCertificate=True;"
    depends_on:
      sqlserver:
        condition: service_healthy
    networks:
      - myschool-network

  sqlserver:
    image: mcr.microsoft.com/mssql/server:2022-latest
    environment:
      ACCEPT_EULA: "Y"
      MSSQL_PID: Developer
      MSSQL_SA_PASSWORD: "${SQL_PASSWORD}"
    ports:
      - "127.0.0.1:1433:1433"
    volumes:
      - sqlserver-data:/var/opt/mssql
    healthcheck:
      test: ["CMD-SHELL", "/opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -P \"$$MSSQL_SA_PASSWORD\" -C -Q \"SELECT 1\" || exit 1"]
      interval: 10s
      timeout: 5s
      retries: 15
      start_period: 30s
    networks:
      - myschool-network

networks:
  myschool-network:
    driver: bridge

volumes:
  sqlserver-data:
'@ | Set-Content "docker-compose.yml" -Encoding utf8

# ==========================================
# 4. Generate local SQL Server password
# ==========================================

if (-not (Test-Path ".env")) {

    $sqlPassword = "Sql!" + `
        [Guid]::NewGuid().ToString("N") + "9a"

    "SQL_PASSWORD=$sqlPassword" |
    Set-Content ".env" -Encoding utf8
}

# Environment template for other developers
@'
SQL_PASSWORD=ReplaceWithStrongPassword
'@ | Set-Content ".env.example" -Encoding utf8

# ==========================================
# 5. Update Git ignore
# ==========================================

@'

# Docker environment secrets
.env
.env.*
!.env.example
'@ | Add-Content ".gitignore"

Write-Host "Docker configuration created successfully!" `
    -ForegroundColor Green

# Validate Docker Compose configuration
docker compose config --quiet

if ($LASTEXITCODE -ne 0) {
    throw "Docker Compose configuration is invalid."
}
