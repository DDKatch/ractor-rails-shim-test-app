-- Seed for the roundhouse/Spinel binary of ractor-rails-shim-test-app.
-- Matches the emitted SQLite schema (db/seed.sql):
-- users(email NOT NULL), posts(title, body, state INT NOT NULL,
-- lock_version INT NOT NULL, comments_count INT NOT NULL, user_id, category_id).
-- A benchmark user mirrors the Rails harness (signin@test.com/password);
-- the password is unused (Devise sign-in is not emitted; the binary's
-- ApplicationController#current_user trusts the seeded user).
DELETE FROM comments WHERE post_id NOT IN (SELECT id FROM posts);
DELETE FROM users;
DELETE FROM posts;
INSERT INTO users (email, encrypted_password, created_at, updated_at)
  VALUES ('signin@test.com', 'bench-placeholder', datetime('now'), datetime('now'));
WITH RECURSIVE seq(n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM seq WHERE n < 50)
INSERT INTO posts (title, body, state, lock_version, comments_count, user_id, created_at, updated_at)
  SELECT
    'Bench post ' || n,
    'Benchmark body for post ' || n || ': ' ||
      'filler sentence making the body at least ten characters long for post ' || n || '.',
    0, 0, 0, (SELECT id FROM users WHERE email = 'signin@test.com'),
    datetime('now'), datetime('now')
  FROM seq;
