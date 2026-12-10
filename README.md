# ETF Loans — Mobile Login Application

## Project Overview

This project develops a Flutter mobile login application matching the ETF Loans website branding,
authenticating borrowers using their mobile number and OTP.

### Architecture

```
Flutter Android Application → Spring Boot REST API → PostgreSQL Database
Flutter must NEVER connect directly to PostgreSQL
```

### Current Status

**Phase 1-6 completed:** Project structure, Spring Boot backend, Flutter application foundation,
API contract, and database design documented.

**Phase 7-8 in progress:** Testing, final documentation, and implementation report.

---

## Quick Start

Set up the supported SDKs and local credentials using the [developer setup guide](docs/DEVELOPMENT-SETUP.md). From the repository root, start the borrower app and check API readiness:

```powershell
./start-be08.ps1
curl.exe --fail http://127.0.0.1:8089/api/health
```

See the [deployment runbook](docs/DEPLOYMENT.md) for hosted QA and production requirements.

The local launcher uses PostgreSQL on port 5432. Run `./start-be08.ps1 -TwilioVerify` for real SMS with the synthetic lending providers. [Windows startup and acceptance](docs/LOCAL-DEVELOPMENT-WINDOWS.md#int-01d-local-provider-modes)

The local launcher uses PostgreSQL on port 5432. Run `./start-be08.ps1 -TwilioVerify` for real SMS with the synthetic lending providers. [Windows startup and acceptance](docs/LOCAL-DEVELOPMENT-WINDOWS.md#int-01d-local-provider-modes)

---

## Project Structure

```
ETF - login/
├── etf-loans-backend/     # Spring Boot Java backend
├── etf-loans-flutter/     # Flutter mobile application
├── docs/
│   ├── API-CONTRACT.md
│   ├── DATABASE-DESIGN.md
│   ├── DEVELOPMENT-SETUP.md
│   └── IMPLEMENTATION-STATUS.md
└── README.md
```

---

## Security

- Flutter must NEVER connect directly to PostgreSQL
- Never expose database credentials in Flutter
- Never hardcode production secrets
- Never store passwords in plain text
- Never implement fake production authentication
- Use secure session storage when authentication is implemented
- Never commit secrets to git

---

## Learn More

- [Backend: etf-loans-backend/README.md (if created)]
- [Flutter: flutter.dev documentation]
- [PostgreSQL: postgresqldocs.com]
- [ETF Loans website: etf-loans.vercel.app]
