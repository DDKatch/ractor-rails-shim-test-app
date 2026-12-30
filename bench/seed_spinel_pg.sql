-- Seed for the roundhouse/Spinel PostgreSQL binary of ractor-rails-shim-test-app.
-- BENCH-WORKAROUND lane: same bench surface as the SQLite spinel binary
-- (bench/seed_spinel.sql) and the Rails harness user signin@test.com, but on
-- the primary Postgres database, with has_secure_password bcrypt in place of
-- Devise's encrypted_password.
-- Password: password123 — the digest was produced by the app's real
-- Devise/BCrypt stack on the host (BCrypt::Password.create).
TRUNCATE comments, posts, users RESTART IDENTITY CASCADE;
INSERT INTO users (email, password_digest, encrypted_password, created_at, updated_at)
  VALUES ('signin@test.com', '$2a$12$6sCAq8fLs/ZWrutDpeWuzuK2uxGHkxKdELZ9rqGNoM94ESjefi/Mu', 'bench-placeholder', now(), now());
WITH RECURSIVE seq(n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM seq WHERE n < 50)
INSERT INTO posts (title, body, category_id, comments_count, lock_version, user_id, created_at, updated_at)
  SELECT
    'Bench post ' || n,
    'Benchmark body for post ' || n || ': filler sentence making the body at least ten characters long for post ' || n || '.',
    1 + (n % 3),
    0, 0,
    (SELECT id FROM users WHERE email = 'signin@test.com'),
    now(), now()
  FROM seq;
