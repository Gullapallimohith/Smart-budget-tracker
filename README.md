# Smart Budget Tracker

A full-stack personal finance and budget management application built with **React**, **Vite**, **Spring Boot 3**, **Spring Security (JWT)**, and **Spring Data JPA (H2 / MySQL)**.

---

## Project Overview

Smart Budget Tracker helps individuals record income and expenses, organize transactions with custom categories, monitor monthly spending limits, and inspect multi-month financial trends through interactive charts. The repository contains both a responsive React single-page frontend and a stateless Spring Boot REST API backend secured with JSON Web Tokens (JWT).

---

## Problem Statement

Managing day-to-day personal finances across spreadsheets or manual notes makes it difficult to:

- Track recurring income and categorized expenses consistently over time.
- Notice when category spending approaches or exceeds a monthly budget target.
- Visualize multi-month cash flow, savings rate, and top spending areas in one place.
- Keep user records isolated and authenticated across web sessions.

---

## Proposed Solution

Smart Budget Tracker addresses these challenges with a two-tier web architecture:

1. **Interactive React Frontend (`frontend/`)** — Provides a dark glassmorphism UI with dashboard summaries, searchable/filterable transaction management, analytics charts, budget goal progress bars, and custom category creation. It also supports standalone local demo mode via `localStorage` and seed data so the UI can be explored immediately without a database server.
2. **Spring Boot REST Backend (`backend/`)** — Implements stateless JWT authentication (`BCrypt` password hashing, `HS256` tokens), user-scoped CRUD endpoints for transactions, categories, and monthly budgets, dashboard aggregation queries, and H2/MySQL persistence via Spring Data JPA.

---

## Key Features

- **Authentication & Registration UI** — Login and sign-up screens (`LoginPage`, `RegisterPage`) with password visibility toggle and password strength indicator; backend `/api/auth/register` and `/api/auth/login` endpoints with BCrypt hashing and JWT issuance.
- **Financial Dashboard** — Overview cards for Net Balance, Monthly Income, Monthly Expenses, and Transaction count, paired with a 6-month Income vs. Expense area chart, top expense category pie chart, and recent transactions list (`Recharts`).
- **Transaction Management** — Full create, edit, and delete workflow with real-time search, type filtering (`ALL`, `INCOME`, `EXPENSE`), category filtering, and sorting by date or amount.
- **Analytics & Insights** — Month selector, Savings Rate, Average Daily Spend, Top Category KPI cards, side-by-side Income vs. Expense bar chart, Savings Trend line chart, and category breakdown views.
- **Monthly Budget Goals** — Per-category monthly spending limits with progress bars, warning thresholds (`>= 80%`), and over-budget alerts.
- **Custom Categories** — Tabbed income/expense category manager with preset emoji icons, color swatches, transaction counts, and deletion support for custom categories (plus 12 seeded global categories on the backend via `DataInitializer`).
- **Automated Testing & CI/CD** — 19 backend JUnit 5 / MockMvc tests covering JWT utilities and controllers, plus GitHub Actions workflows for CI (`.github/workflows/ci.yml`) and GitHub Pages frontend deployment (`.github/workflows/deploy.yml`).

---

## Technology Stack

| Layer | Technologies |
| --- | --- |
| **Frontend** | React 19, Vite 8, React Router DOM 7 (`HashRouter`), Recharts 3, Lucide React, Axios, date-fns, Oxlint |
| **Backend** | Java 17+, Spring Boot 3.2.0, Spring Web, Spring Security, Spring Data JPA, Jakarta Bean Validation, Lombok |
| **Authentication** | Stateless JWT (`io.jsonwebtoken:jjwt` 0.12.3), BCrypt password hashing |
| **Database** | H2 in-memory database (default dev profile) & MySQL 8 (`mysql-connector-j`) |
| **Build & CI/CD** | Maven Wrapper (`mvnw` / `mvnw.cmd`), npm, GitHub Actions |

---

## System Architecture

```mermaid
flowchart LR
    User["User Browser"] --> UI["React + Vite Frontend (Port 5173)"]
    UI -->|"Local Demo State / localStorage"| LocalState["AppContext & AuthContext"]
    UI -->|"Axios REST Client + Bearer JWT"| Security["Spring Security + JwtAuthFilter (Port 8081)"]

    subgraph Backend["Spring Boot 3.2 Backend"]
        Security --> AuthCtrl["AuthController (/api/auth)"]
        Security --> TxCtrl["TransactionController (/api/transactions)"]
        Security --> CatCtrl["CategoryController (/api/categories)"]
        Security --> BudgetCtrl["BudgetController (/api/budgets)"]
        Security --> DashCtrl["DashboardController (/api/dashboard)"]

        AuthCtrl --> JPA["Spring Data JPA Repositories"]
        TxCtrl --> JPA
        CatCtrl --> JPA
        BudgetCtrl --> JPA
        DashCtrl --> JPA
        Seeder["DataInitializer (Default Categories)"] --> JPA
    end

    JPA -->|"Dev Profile (h2)"| H2["H2 In-Memory DB (/h2-console)"]
    JPA -->|"Prod Profile (mysql)"| MySQL["MySQL 8 Database"]
```

---

## Project Folder Structure

```text
Smart-budget-tracker/
├── .github/
│   └── workflows/
│       ├── ci.yml                     # Frontend lint/build & backend Maven test CI
│       └── deploy.yml                 # GitHub Pages deployment for frontend/dist
├── backend/
│   ├── .mvn/wrapper/                  # Maven Wrapper configuration & downloader
│   ├── src/
│   │   ├── main/
│   │   │   ├── java/com/budget/tracker/
│   │   │   │   ├── config/            # DataInitializer, SecurityConfig (CORS, BCrypt, stateless JWT)
│   │   │   │   ├── controller/        # Auth, Transaction, Category, Budget, Dashboard REST controllers
│   │   │   │   ├── dto/               # Request/Response records
│   │   │   │   ├── model/             # JPA entities: User, Category, Transaction, Budget
│   │   │   │   ├── repository/        # Spring Data JPA repositories & JPQL queries
│   │   │   │   ├── security/          # JwtUtil, JwtAuthFilter
│   │   │   │   └── BudgetTrackerApplication.java
│   │   │   └── resources/
│   │   │       └── application.properties
│   │   └── test/java/com/budget/tracker/
│   │       ├── controller/            # MockMvc integration tests for all 5 controllers
│   │       ├── security/              # JwtUtilTest
│   │       └── BudgetTrackerApplicationTests.java
│   ├── mvnw / mvnw.cmd                # Maven Wrapper scripts
│   └── pom.xml                        # Backend dependencies & build config
├── frontend/
│   ├── public/                        # Static favicon and SVG icons
│   ├── src/
│   │   ├── assets/                    # Static image assets
│   │   ├── components/                # Sidebar, ToastContainer
│   │   ├── context/                   # AuthContext, AppContext, useAuth, useApp
│   │   ├── data/                      # mockData.js (sample dataset for standalone UI)
│   │   ├── pages/                     # Login, Register, Dashboard, Transactions, Analytics, Budgets, Categories
│   │   ├── services/                  # api.js (Axios client targeting http://localhost:8081/api)
│   │   ├── App.jsx / App.css / index.css / main.jsx
│   ├── index.html
│   ├── package.json
│   └── vite.config.js
├── scripts/                           # Windows PowerShell automatic GitHub sync service & controls
├── .env.example                       # Safe template for local environment variables
├── .gitignore                         # Excludes secrets, DB files, logs, caches, build outputs
└── README.md
```

---

## Installation Instructions

### Prerequisites

- **Node.js** (v20+ / v22 recommended; tested in CI with Node 22) and **npm**
- **Java Development Kit (JDK) 17+** (Maven Wrapper is included in `backend/`, so a separate Maven installation is optional)
- **MySQL 8** *(optional — required only if switching away from the default H2 in-memory database)*

### Clone & Install Dependencies

```bash
git clone https://github.com/Gullapallimohith/Smart-budget-tracker.git
cd Smart-budget-tracker

# Install frontend dependencies
cd frontend
npm install
cd ..
```

---

## Environment Configuration

1. Copy `.env.example` to `.env` for local reference if configuring custom environment values (never commit `.env`):

   ```bash
   cp .env.example .env
   ```

2. Backend defaults are defined in `backend/src/main/resources/application.properties`:
   - `server.port=8081`
   - `allowed.origins=http://localhost:5173`
   - `spring.profiles.active=h2` (uses in-memory `jdbc:h2:mem:budgetdb` with `create-drop` DDL)
   - `jwt.expiration=86400000` (24 hours)

   > **Security Note:** Replace the development `jwt.secret` value by supplying a strong `JWT_SECRET` environment variable (and set `SPRING_DATASOURCE_URL`, `SPRING_DATASOURCE_USERNAME`, and `SPRING_DATASOURCE_PASSWORD` via environment variables or an ignored `application-local.properties`) before any non-local deployment.

3. Frontend API service base URL (`frontend/src/services/api.js`) defaults to `http://localhost:8081/api`.

---

## How to Run the Project

### 1. Run Frontend (Standalone Demo Mode Supported)

```bash
cd frontend
npm run dev
```

Open **http://localhost:5173/smart-budget-trackers/** in your browser.
*(Any email and a password of at least 6 characters works in the standalone UI; default pre-filled demo email is `demo@budgetsmart.in`.)*

### 2. Run Backend (Spring Boot + H2)

In a separate terminal:

```bash
cd backend
# Windows
.\mvnw.cmd spring-boot:run

# macOS / Linux
./mvnw spring-boot:run
```

- Backend API base URL: **http://localhost:8081**
- H2 Console: **http://localhost:8081/h2-console** (JDBC URL: `jdbc:h2:mem:budgetdb`, User: `sa`, Password: empty)

### 3. Run Backend Tests & Frontend Build

```bash
# Backend tests (19 JUnit 5 / MockMvc tests)
cd backend
.\mvnw.cmd test    # or ./mvnw test

# Frontend production build
cd ../frontend
npm run build
```

---

## Automatic GitHub Synchronization (Windows)

The `scripts/` directory includes a PowerShell-based background sync service (`scripts/auto-sync.ps1`), pre-commit secret scanner (`scripts/secret-scan.ps1`), and management CLI (`scripts/sync-service.ps1`):

```powershell
powershell -ExecutionPolicy Bypass -File scripts\sync-service.ps1 start
powershell -ExecutionPolicy Bypass -File scripts\sync-service.ps1 stop
powershell -ExecutionPolicy Bypass -File scripts\sync-service.ps1 restart
powershell -ExecutionPolicy Bypass -File scripts\sync-service.ps1 status
powershell -ExecutionPolicy Bypass -File scripts\sync-service.ps1 logs
powershell -ExecutionPolicy Bypass -File scripts\sync-service.ps1 scan
```

It waits 60 seconds after the last eligible file change, runs secret scanning before every commit, checks remote changes before pushing without force-pushing, pauses on conflicts, and retries failed pushes when network connectivity returns.

---

## REST API Endpoints (Backend)

| Resource | Method | Endpoint | Auth Required |
| --- | --- | --- | --- |
| Auth | `POST` | `/api/auth/register` | No |
| Auth | `POST` | `/api/auth/login` | No |
| Transactions | `GET` | `/api/transactions` | Bearer JWT |
| Transactions | `GET` | `/api/transactions/month/{year}/{month}` | Bearer JWT |
| Transactions | `POST` | `/api/transactions` | Bearer JWT |
| Transactions | `PUT` | `/api/transactions/{id}` | Bearer JWT |
| Transactions | `DELETE` | `/api/transactions/{id}` | Bearer JWT |
| Categories | `GET` | `/api/categories` | Bearer JWT |
| Categories | `POST` | `/api/categories` | Bearer JWT |
| Categories | `DELETE` | `/api/categories/{id}` | Bearer JWT |
| Budgets | `GET` | `/api/budgets/{year}/{month}` | Bearer JWT |
| Budgets | `POST` | `/api/budgets` | Bearer JWT |
| Budgets | `DELETE` | `/api/budgets/{id}` | Bearer JWT |
| Dashboard | `GET` | `/api/dashboard/stats/{year}/{month}` | Bearer JWT |
| Dashboard | `GET` | `/api/dashboard/trend` | Bearer JWT |

---

## Screenshots

No application screenshots are currently included in the repository. Add screenshots under `docs/screenshots/` and reference them here when ready.

---

## Future Enhancements

- Connect `AuthContext` and `AppContext` directly to the Spring Boot REST endpoints in `frontend/src/services/api.js` with an environment-driven toggle between live API mode and demo mode.
- Externalize `jwt.secret` and CORS origins strictly through environment placeholders across profiles (`application-prod.properties`).
- Support dynamic month/year navigation across Dashboard and Budgets instead of fixed default periods, plus CSV/PDF report exports.
- Add frontend unit/component tests (e.g., Vitest + React Testing Library) alongside the existing backend MockMvc test suite.

---

## Author

**G. Mohith**
GitHub: [@Gullapallimohith](https://github.com/Gullapallimohith)
