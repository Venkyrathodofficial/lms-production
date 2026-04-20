-- LMS database schema (PostgreSQL)
-- Adapted for Railway PostgreSQL

DROP DATABASE IF EXISTS lms;

CREATE DATABASE lms
  WITH ENCODING 'UTF8';

\c lms;

-- =========================
-- Schools / Class structure
-- =========================

CREATE TABLE IF NOT EXISTS schools (
  id SERIAL PRIMARY KEY,
  school_code CHAR(4) NOT NULL UNIQUE, -- used for roll_no suffix (last 2 chars)
  school_name VARCHAR(255),
  district VARCHAR(100),
  mandal VARCHAR(100),
  active_status BOOLEAN DEFAULT true,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS grades (
  id SMALLINT PRIMARY KEY, -- expected: 6..10
  grade_label VARCHAR(50) NOT NULL
);

CREATE TABLE IF NOT EXISTS sections (
  id SERIAL PRIMARY KEY,
  school_id INTEGER NOT NULL,
  grade_id SMALLINT NOT NULL,
  section_code VARCHAR(10) NOT NULL, -- currently A/B/C/D, future-proof as text
  UNIQUE (school_id, grade_id, section_code),
  FOREIGN KEY (school_id) REFERENCES schools(id) ON DELETE CASCADE,
  FOREIGN KEY (grade_id) REFERENCES grades(id) ON DELETE RESTRICT
);

-- =========================
-- Subjects (for teacher assignment)
-- =========================

CREATE TABLE IF NOT EXISTS subjects (
  id SERIAL PRIMARY KEY,
  subject_name VARCHAR(100) NOT NULL UNIQUE,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- Optional normalization: which subjects belong to which grade.
CREATE TABLE IF NOT EXISTS grade_subjects (
  grade_id SMALLINT NOT NULL,
  subject_id INTEGER NOT NULL,
  PRIMARY KEY (grade_id, subject_id),
  FOREIGN KEY (grade_id) REFERENCES grades(id) ON DELETE CASCADE,
  FOREIGN KEY (subject_id) REFERENCES subjects(id) ON DELETE CASCADE
);

-- =========================
-- Roles
-- =========================

CREATE TABLE IF NOT EXISTS admins (
  id SERIAL PRIMARY KEY, -- displayed as 4-digit in UI (0001..)
  name VARCHAR(255) NOT NULL,
  email VARCHAR(255) NOT NULL UNIQUE,
  password VARCHAR(255) NOT NULL,
  role VARCHAR(30) NOT NULL DEFAULT 'admin',
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS teachers (
  id SERIAL PRIMARY KEY, -- displayed as 4-digit in UI (0001..)
  full_name VARCHAR(255) NOT NULL,
  email VARCHAR(255) NOT NULL UNIQUE,
  password VARCHAR(255) NOT NULL,
  role VARCHAR(30) NOT NULL DEFAULT 'teacher',
  school_id INTEGER NOT NULL,
  subject_id INTEGER, -- assigned/updated later by admin (one subject per teacher)
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (school_id) REFERENCES schools(id) ON DELETE CASCADE,
  FOREIGN KEY (subject_id) REFERENCES subjects(id) ON DELETE SET NULL
);

-- Admins can own multiple schools
CREATE TABLE IF NOT EXISTS admin_schools (
  admin_id INTEGER NOT NULL,
  school_id INTEGER NOT NULL,
  PRIMARY KEY (admin_id, school_id),
  FOREIGN KEY (admin_id) REFERENCES admins(id) ON DELETE CASCADE,
  FOREIGN KEY (school_id) REFERENCES schools(id) ON DELETE CASCADE
);

-- Teacher QR: one QR id-card per teacher (token maps back to teacher_id)
CREATE TABLE IF NOT EXISTS teacher_qr_codes (
  id SERIAL PRIMARY KEY,
  teacher_id INTEGER NOT NULL UNIQUE,
  qr_token VARCHAR(255) NOT NULL UNIQUE, -- UUID or random string
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (teacher_id) REFERENCES teachers(id) ON DELETE CASCADE
);

-- =========================
-- Students
-- =========================

CREATE TABLE IF NOT EXISTS students (
  id SERIAL PRIMARY KEY,
  roll_no VARCHAR(20) NOT NULL, -- e.g. 1234567890 (10 digits: school_code + grade + section + student_no)
  full_name VARCHAR(255) NOT NULL,
  section_id INTEGER NOT NULL,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  UNIQUE (roll_no),
  FOREIGN KEY (section_id) REFERENCES sections(id) ON DELETE CASCADE
);

-- Student QR: one QR id-card per student (token maps back to student_id)
CREATE TABLE IF NOT EXISTS student_qr_codes (
  id SERIAL PRIMARY KEY,
  student_id INTEGER NOT NULL UNIQUE,
  qr_token VARCHAR(255) NOT NULL UNIQUE, -- UUID or random string
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (student_id) REFERENCES students(id) ON DELETE CASCADE
);

-- =========================
-- Syllabus / Curriculum
-- =========================

CREATE TABLE IF NOT EXISTS syllabus_months (
  id SERIAL PRIMARY KEY,
  grade_id SMALLINT NOT NULL,
  month_name VARCHAR(20) NOT NULL, -- e.g. 'January', 'February'
  month_order SMALLINT NOT NULL, -- 1=Jan, 2=Feb, ..., 12=Dec
  UNIQUE (grade_id, month_name),
  FOREIGN KEY (grade_id) REFERENCES grades(id) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS topics (
  id SERIAL PRIMARY KEY,
  syllabus_month_id INTEGER NOT NULL,
  topic_name VARCHAR(255) NOT NULL,
  topic_order SMALLINT NOT NULL DEFAULT 1, -- order within month
  status VARCHAR(20) NOT NULL DEFAULT 'pending', -- pending, active, completed
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (syllabus_month_id) REFERENCES syllabus_months(id) ON DELETE CASCADE
);

-- Micro-lessons within topics
CREATE TABLE IF NOT EXISTS micro_lessons (
  id SERIAL PRIMARY KEY,
  topic_id INTEGER NOT NULL,
  lesson_name VARCHAR(255) NOT NULL,
  lesson_order SMALLINT NOT NULL DEFAULT 1, -- order within topic
  content TEXT, -- lesson content (text/markdown)
  status VARCHAR(20) NOT NULL DEFAULT 'pending', -- pending, active, completed
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (topic_id) REFERENCES topics(id) ON DELETE CASCADE
);

-- =========================
-- Quizzes / Assessments
-- =========================

CREATE TABLE IF NOT EXISTS quizzes (
  id SERIAL PRIMARY KEY,
  micro_lesson_id INTEGER NOT NULL,
  quiz_name VARCHAR(255) NOT NULL,
  quiz_type VARCHAR(20) NOT NULL DEFAULT 'multiple_choice', -- multiple_choice, true_false, etc.
  total_questions SMALLINT NOT NULL DEFAULT 0,
  passing_score SMALLINT NOT NULL DEFAULT 70, -- percentage
  time_limit_minutes SMALLINT, -- optional
  status VARCHAR(20) NOT NULL DEFAULT 'draft', -- draft, published, archived
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (micro_lesson_id) REFERENCES micro_lessons(id) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS quiz_questions (
  id SERIAL PRIMARY KEY,
  quiz_id INTEGER NOT NULL,
  question_text TEXT NOT NULL,
  question_type VARCHAR(20) NOT NULL DEFAULT 'multiple_choice', -- multiple_choice, true_false, short_answer
  options JSONB, -- array of options for multiple choice
  correct_answer TEXT, -- or JSONB for multiple correct
  explanation TEXT, -- optional explanation
  points SMALLINT NOT NULL DEFAULT 1,
  question_order SMALLINT NOT NULL DEFAULT 1,
  FOREIGN KEY (quiz_id) REFERENCES quizzes(id) ON DELETE CASCADE
);

-- Student quiz attempts
CREATE TABLE IF NOT EXISTS quiz_attempts (
  id SERIAL PRIMARY KEY,
  student_id INTEGER NOT NULL,
  quiz_id INTEGER NOT NULL,
  started_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  completed_at TIMESTAMP,
  score SMALLINT, -- percentage
  total_points SMALLINT,
  status VARCHAR(20) NOT NULL DEFAULT 'in_progress', -- in_progress, completed, timed_out
  answers JSONB, -- student's answers
  FOREIGN KEY (student_id) REFERENCES students(id) ON DELETE CASCADE,
  FOREIGN KEY (quiz_id) REFERENCES quizzes(id) ON DELETE CASCADE
);

-- =========================
-- Attendance
-- =========================

CREATE TABLE IF NOT EXISTS attendance_records (
  id SERIAL PRIMARY KEY,
  student_id INTEGER NOT NULL,
  teacher_id INTEGER NOT NULL,
  topic_id INTEGER, -- optional: attendance for specific topic
  attendance_date DATE NOT NULL,
  status VARCHAR(10) NOT NULL DEFAULT 'present', -- present, absent, late
  marked_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  UNIQUE (student_id, attendance_date),
  FOREIGN KEY (student_id) REFERENCES students(id) ON DELETE CASCADE,
  FOREIGN KEY (teacher_id) REFERENCES teachers(id) ON DELETE CASCADE,
  FOREIGN KEY (topic_id) REFERENCES topics(id) ON DELETE SET NULL
);

-- =========================
-- Performance / Marks
-- =========================

CREATE TABLE IF NOT EXISTS student_marks (
  id SERIAL PRIMARY KEY,
  student_id INTEGER NOT NULL,
  quiz_attempt_id INTEGER, -- optional: marks from quiz
  topic_id INTEGER, -- optional: marks for topic
  marks_obtained SMALLINT NOT NULL,
  total_marks SMALLINT NOT NULL,
  grade VARCHAR(5), -- A, B, C, D, F
  remarks TEXT,
  marked_by INTEGER NOT NULL, -- teacher_id
  marked_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (student_id) REFERENCES students(id) ON DELETE CASCADE,
  FOREIGN KEY (quiz_attempt_id) REFERENCES quiz_attempts(id) ON DELETE SET NULL,
  FOREIGN KEY (topic_id) REFERENCES topics(id) ON DELETE CASCADE,
  FOREIGN KEY (marked_by) REFERENCES teachers(id) ON DELETE CASCADE
);

-- =========================
-- Materials / Uploads
-- =========================

CREATE TABLE IF NOT EXISTS uploaded_files (
  id SERIAL PRIMARY KEY,
  file_name VARCHAR(255) NOT NULL,
  file_path VARCHAR(500) NOT NULL, -- S3/R2 path
  file_type VARCHAR(50), -- ppt, pdf, image, etc.
  uploaded_by INTEGER NOT NULL, -- admin or teacher id
  topic_id INTEGER, -- optional association
  micro_lesson_id INTEGER, -- optional
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (uploaded_by) REFERENCES admins(id) ON DELETE CASCADE,
  FOREIGN KEY (topic_id) REFERENCES topics(id) ON DELETE SET NULL,
  FOREIGN KEY (micro_lesson_id) REFERENCES micro_lessons(id) ON DELETE SET NULL
);

-- =========================
-- Indexes for performance
-- =========================

CREATE INDEX idx_teachers_school ON teachers(school_id);
CREATE INDEX idx_students_section ON students(section_id);
CREATE INDEX idx_topics_syllabus_month ON topics(syllabus_month_id);
CREATE INDEX idx_micro_lessons_topic ON micro_lessons(topic_id);
CREATE INDEX idx_quiz_questions_quiz ON quiz_questions(quiz_id);
CREATE INDEX idx_quiz_attempts_student ON quiz_attempts(student_id);
CREATE INDEX idx_quiz_attempts_quiz ON quiz_attempts(quiz_id);
CREATE INDEX idx_attendance_student ON attendance_records(student_id);
CREATE INDEX idx_attendance_date ON attendance_records(attendance_date);
CREATE INDEX idx_student_marks_student ON student_marks(student_id);
CREATE INDEX idx_uploaded_files_topic ON uploaded_files(topic_id);