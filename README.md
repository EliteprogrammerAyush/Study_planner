# PlacementOS — Personal Study Planner

An offline-first Flutter desktop/mobile application for the 20 Dec 2026–19 Jun 2027 placement preparation plan.

## Architecture and delivery plan

### Architecture

- **Clients:** Flutter for Windows and Android, with iOS support where platform plugins permit.
- **Local-first data:** SQLite is the immediate source of truth for task status, notes, and session records. Edits are queued for sync, rather than blocked on network access.
- **Cloud:** Supabase Auth + Postgres, with user-scoped row-level security. A stable client-generated UUID and idempotent upsert strategy prevent duplicate records. Offline mutations will be stored in a sync outbox and retried on connectivity restoration.
- **Notifications:** local scheduled notifications on each device. Windows startup must be installed through a Windows startup shortcut/packaged-app integration, not a web notification. Mobile scheduling is subject to OS background limits and runtime permission. Push/FCM is a later cross-device extension and requires Firebase project credentials.
- **Separation:** feature-first UI over repositories and domain models; platform integrations stay behind services. No static values are counted as real progress; initial plan rows are schedule data, not completed activity.

### Project structure

```text
lib/
  main.dart                 App entry and Material 3 theme
  data/                     SQLite and Supabase repositories
  domain/                   Plan, task, session and profile models
  features/                 Dashboard, Today, Roadmap, Calendar, trackers, analytics, settings
  services/                 Sync, notification, timer, export
  shared/                   Reusable components and design tokens
supabase/migrations/        Postgres schema, indexes and RLS policies
windows/                    Flutter Windows runner and startup integration
android/                    Android app and notification configuration
docs/                       Architecture, setup, roadmap and release instructions
```

### Data model

`profiles` (auth user + timezone/target dates), `preferences` (study blocks and notification options), `roadmap_phases`, `study_weeks`, `study_days`, `study_tasks` (planned status, schedule, topic, priority, notes), `study_sessions` (actual elapsed time), `dsa_problems`, `projects`, `project_tasks`, `soft_skill_practice`, `notification_events`, and `sync_outbox`. Every user-owned table uses `user_id` and RLS. Task status changes are idempotent updates; actual focus time is stored only in session records.

### Development roadmap

1. Architecture, data model, shared theme, and working offline dashboard.
2. Authentication, profile/preferences, roadmap and editable daily schedule.
3. Task lifecycle, focus timer, calendar, trackers, analytics and export.
4. Native notifications, Windows startup registration and mobile notification settings.
5. Sync outbox, conflict policy, RLS, offline recovery and cross-device verification.
6. Windows/Android release builds, setup guide and device-level verification.

## Current implementation

The application now includes a responsive local-first dashboard, date navigation, generated 182-day task data, task completion/skip/reschedule actions, personal task notes, a continuous/Pomodoro timer with SQLite session logging, roadmap and calendar views, DSA problem tracking, project tracking, soft-skills practice logs, analytics, and settings/status pages. Configurable Supabase email authentication and manual task/focus-session synchronization are also implemented; local SQLite remains available when Supabase credentials are not supplied.

The schedule is generated from the supplied phase topic lists, in prerequisite order. **The brief references a separate first-30-day daily schedule and weekly timetable, but neither is included in the attachment;** therefore the app cannot claim to preserve those exact source schedules until they are supplied.

Supabase credentials are not included in the repository. Background sync, native notification delivery, Windows startup registration, mobile permission setup, device testing, and distributable builds still require platform credentials and operating-system setup; they are not presented as fake or completed functionality.

## Cloud configuration

Run the Supabase migration in `supabase/migrations/202612160001_initial_schema.sql`, then supply your project URL and publishable/anon key at run time:

```powershell
flutter run -d windows `
  --dart-define=SUPABASE_URL=https://your-project.supabase.co `
  --dart-define=SUPABASE_ANON_KEY=your-publishable-or-anon-key
```

Open **Settings → Cloud synchronization** to create an account or sign in, then choose **Sync now**. Task changes and focus sessions are queued in SQLite and uploaded with idempotent upserts. A failed upload remains in the outbox and can be retried.

## Build prerequisites

Install Flutter stable, Android Studio/Android SDK, and Visual Studio with **Desktop development with C++** for Windows. Then run:

```powershell
flutter pub get
flutter run -d windows
flutter run -d android
```

The application has been analyzed with the current Flutter SDK. Device-level testing and release builds remain platform-dependent.
