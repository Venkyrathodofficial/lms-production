import "dotenv/config";
import express from "express";
import cors from "cors";
import pkg from 'pg';
const { Pool } = pkg;
import bcrypt from "bcrypt";
import fs from "fs";
import path from "path";
import os from "os";
import { execFile, exec } from "child_process";
import { promisify } from "util";
import QRCode from "qrcode";
import archiver from "archiver";
import JSZip from "jszip";
import { S3Client, PutObjectCommand, GetObjectCommand } from "@aws-sdk/client-s3";
import multer from "multer";

const execFileAsync = promisify(execFile);
const execAsync = promisify(exec);

const app = express();
app.use(cors());
const jsonLimitBytes = 100 * 1024 * 1024; // 100 MB
app.use(express.json({ limit: jsonLimitBytes }));
app.use(express.urlencoded({ extended: true, limit: jsonLimitBytes }));

// Database connection
const pool = new Pool({
  connectionString: process.env.DATABASE_URL,
  ssl: process.env.NODE_ENV === 'production' ? { rejectUnauthorized: false } : false
});

// R2 Storage
const s3Client = new S3Client({
  region: 'auto',
  endpoint: process.env.R2_ENDPOINT,
  credentials: {
    accessKeyId: process.env.R2_ACCESS_KEY_ID,
    secretAccessKey: process.env.R2_SECRET_ACCESS_KEY,
  },
});

const BUCKET_NAME = process.env.R2_BUCKET_NAME;

// Multer for file uploads
const upload = multer({ storage: multer.memoryStorage() });

// Routes

// Health check
app.get('/health', (req, res) => {
  res.json({ ok: true });
});

// Auth routes
app.post('/api/login', async (req, res) => {
  const { email, password, role } = req.body;
  try {
    let query, params;
    if (role === 'admin') {
      query = 'SELECT id, name as full_name, email, password FROM admins WHERE email = $1';
      params = [email];
    } else if (role === 'teacher') {
      query = 'SELECT id, full_name, email, password FROM teachers WHERE email = $1';
      params = [email];
    } else {
      return res.status(400).json({ error: 'Invalid role' });
    }
    const result = await pool.query(query, params);
    if (result.rows.length === 0) {
      return res.status(401).json({ error: 'Invalid credentials' });
    }
    const user = result.rows[0];
    const validPassword = await bcrypt.compare(password, user.password);
    if (!validPassword) {
      return res.status(401).json({ error: 'Invalid credentials' });
    }
    res.json({ user: { id: user.id, name: user.full_name, email: user.email, role } });
  } catch (error) {
    console.error(error);
    res.status(500).json({ error: 'Server error' });
  }
});

// All data
app.get('/api/all', async (req, res) => {
  try {
    // Schools with counts
    const schoolsQuery = `
      SELECT s.id, s.school_name as name, s.school_code as code, s.district, s.mandal,
             COUNT(DISTINCT t.id) as teachers,
             COUNT(DISTINCT st.id) as students,
             COUNT(DISTINCT sec.id) as classes,
             COUNT(DISTINCT ls.id) as sessionsCompleted,
             s.active_status as activeStatus
      FROM schools s
      LEFT JOIN teachers t ON t.school_id = s.id
      LEFT JOIN sections sec ON sec.school_id = s.id
      LEFT JOIN students st ON st.section_id = sec.id
      LEFT JOIN live_sessions ls ON ls.teacher_id = t.id
      GROUP BY s.id
    `;
    const schools = await pool.query(schoolsQuery);

    // Classes
    const classesQuery = `
      SELECT c.id, c.name, sec.section_code as section, g.grade_label as grade, COUNT(st.id) as studentCount
      FROM classes c
      JOIN sections sec ON c.section_id = sec.id
      JOIN grades g ON sec.grade_id = g.id
      LEFT JOIN students st ON st.section_id = sec.id
      GROUP BY c.id, sec.section_code, g.grade_label
    `;
    const classes = await pool.query(classesQuery);

    // Teachers
    const teachersQuery = `
      SELECT t.id, t.full_name as name, t.email, s.id as schoolId, array_agg(sub.subject_name) as subjects, array_agg(c.id) as classIds
      FROM teachers t
      JOIN schools s ON t.school_id = s.id
      LEFT JOIN teacher_assignments ta ON ta.teacher_id = t.id
      LEFT JOIN subjects sub ON ta.subject_id = sub.id
      LEFT JOIN classes c ON ta.class_id = c.id
      GROUP BY t.id, s.id
    `;
    const teachers = await pool.query(teachersQuery);

    // Students
    const studentsQuery = `
      SELECT st.id, st.roll_no as rollNo, st.full_name as name, sec.section_code as section, c.id as classId, s.id as schoolId, st.score
      FROM students st
      JOIN sections sec ON st.section_id = sec.id
      LEFT JOIN classes c ON c.section_id = sec.id
      JOIN schools s ON sec.school_id = s.id
    `;
    const students = await pool.query(studentsQuery);

    // Subjects
    const subjects = await pool.query('SELECT id, subject_name as name, icon, grades FROM subjects');

    // Chapters
    const chapters = await pool.query('SELECT id, subject_id as subjectId, name, grade, order_index as "order", chapter_no as chapterNo, month_label as monthLabel, periods, teaching_plan_summary as teachingPlanSummary, concepts, textbook_chunk_pdf_path as textbookChunkPdfPath FROM chapters');

    // Topics
    const topicsQuery = `
      SELECT t.id, t.chapter_id as chapterId, t.name, t.order_index as "order", t.status, t.topic_ppt_path as topicPptPath, t.materials
      FROM topics t
    `;
    const topics = await pool.query(topicsQuery);

    // Other tables
    const studentQuizResults = await pool.query('SELECT student_id as studentId, chapter_id as chapterId, score, total, date, answers FROM student_quiz_results');
    const activityLogs = await pool.query('SELECT id, user_name as user, role, action, school_name as school, class_name as class, timestamp, gps FROM activity_logs');
    const classStatus = await pool.query('SELECT id, date, class_id as classId, subject_id as subjectId, status, teacher_id as teacherId, reason FROM class_status');
    const leaveApplications = await pool.query('SELECT id, teacher_id as teacherId, date, reason, status, applied_on as appliedOn FROM leave_applications');
    const classRecordings = await pool.query('SELECT id, teacher_id as teacherId, class_id as classId, subject_name as subject, chapter_name as chapter, date, duration, size, status FROM class_recordings');
    const homework = await pool.query('SELECT id, class_id as classId, subject_name as subjectName, chapter_name as chapterName, title, due_date as dueDate, assigned_date as assignedDate, submissions, total_students as totalStudents FROM homework');
    const studentAttendance = await pool.query('SELECT student_id as studentId, present, total, percentage FROM student_attendance');
    const studyMaterials = await pool.query('SELECT id, chapter_id as chapterId, type, title, url FROM study_materials');
    const liveSessions = await pool.query('SELECT id, teacher_id as teacherId, class_id as classId, subject_id as subjectId, chapter_id as chapterId, topic_id as topicId, topic_name as topicName, teacher_name as teacherName, class_name as className, subject_name as subjectName, start_time as startTime, status, attendance_marked as attendanceMarked, quiz_submitted as quizSubmitted, recording_id as recordingId FROM live_sessions');
    const chapterQuizzes = await pool.query('SELECT id, chapter_id as chapterId, question, options, correct FROM chapter_quizzes');

    // Impact metrics
    const impactMetrics = {
      schoolsOnboarded: schools.rows.length,
      teachersActive: teachers.rows.length,
      studentsReached: students.rows.length,
      sessionsCompleted: (await pool.query('SELECT COUNT(*) as count FROM live_sessions WHERE status = \'completed\'')).rows[0].count,
      quizParticipation: studentQuizResults.rows.length
    };
    const teacherEffectiveness = []; // Placeholder

    res.json({
      schools: schools.rows,
      classes: classes.rows,
      teachers: teachers.rows,
      students: students.rows,
      subjects: subjects.rows,
      chapters: chapters.rows,
      topics: topics.rows,
      studentQuizResults: studentQuizResults.rows,
      activityLogs: activityLogs.rows,
      classStatus: classStatus.rows,
      leaveApplications: leaveApplications.rows,
      classRecordings: classRecordings.rows,
      homework: homework.rows,
      studentAttendance: studentAttendance.rows,
      studyMaterials: studyMaterials.rows,
      liveSessions: liveSessions.rows,
      chapterQuizzes: chapterQuizzes.rows,
      impactMetrics,
      teacherEffectiveness
    });
  } catch (error) {
    console.error(error);
    res.status(500).json({ error: 'Server error' });
  }
});

// Schools
app.get('/api/schools', async (req, res) => {
  try {
    const result = await pool.query('SELECT * FROM schools');
    res.json(result.rows);
  } catch (error) {
    console.error(error);
    res.status(500).json({ error: 'Server error' });
  }
});

app.post('/api/schools', async (req, res) => {
  const { school_code, school_name } = req.body;
  try {
    const result = await pool.query(
      'INSERT INTO schools (school_code, school_name) VALUES ($1, $2) RETURNING *',
      [school_code, school_name]
    );
    res.json(result.rows[0]);
  } catch (error) {
    console.error(error);
    res.status(500).json({ error: 'Server error' });
  }
});

// Teachers
app.get('/api/teachers', async (req, res) => {
  try {
    const result = await pool.query(`
      SELECT t.*, s.school_name, sub.subject_name
      FROM teachers t
      JOIN schools s ON t.school_id = s.id
      LEFT JOIN subjects sub ON t.subject_id = sub.id
    `);
    res.json(result.rows);
  } catch (error) {
    console.error(error);
    res.status(500).json({ error: 'Server error' });
  }
});

app.post('/api/teachers', async (req, res) => {
  const { full_name, email, password, school_id, subject_id } = req.body;
  try {
    const hashedPassword = await bcrypt.hash(password, 10);
    const result = await pool.query(
      'INSERT INTO teachers (full_name, email, password, school_id, subject_id) VALUES ($1, $2, $3, $4, $5) RETURNING *',
      [full_name, email, hashedPassword, school_id, subject_id]
    );
    res.json(result.rows[0]);
  } catch (error) {
    console.error(error);
    res.status(500).json({ error: 'Server error' });
  }
});

// Teacher assignments
app.get('/api/teachers/:teacherId/assignments', async (req, res) => {
  const { teacherId } = req.params;
  try {
    const result = await pool.query(`
      SELECT ta.id, ta.teacher_id as teacherId, s.id as schoolId, c.id as classId, sub.id as subjectId, sub.subject_name as subjectName, c.name as className, s.school_name as schoolName
      FROM teacher_assignments ta
      JOIN schools s ON ta.school_id = s.id
      JOIN classes c ON ta.class_id = c.id
      JOIN subjects sub ON ta.subject_id = sub.id
      WHERE ta.teacher_id = $1
    `, [teacherId]);
    res.json({ assignments: result.rows });
  } catch (error) {
    console.error(error);
    res.status(500).json({ error: 'Server error' });
  }
});

// Students
app.get('/api/students', async (req, res) => {
  try {
    const result = await pool.query(`
      SELECT st.*, sec.section_code, g.grade_label, s.school_name
      FROM students st
      JOIN sections sec ON st.section_id = sec.id
      JOIN grades g ON sec.grade_id = g.id
      JOIN schools s ON sec.school_id = s.id
    `);
    res.json(result.rows);
  } catch (error) {
    console.error(error);
    res.status(500).json({ error: 'Server error' });
  }
});

app.post('/api/students', async (req, res) => {
  const { roll_no, full_name, section_id } = req.body;
  try {
    const result = await pool.query(
      'INSERT INTO students (roll_no, full_name, section_id) VALUES ($1, $2, $3) RETURNING *',
      [roll_no, full_name, section_id]
    );
    res.json(result.rows[0]);
  } catch (error) {
    console.error(error);
    res.status(500).json({ error: 'Server error' });
  }
});

// File upload to R2
app.post('/api/upload', upload.single('file'), async (req, res) => {
  const file = req.file;
  if (!file) {
    return res.status(400).json({ error: 'No file uploaded' });
  }

  const fileName = `${Date.now()}-${file.originalname}`;
  const uploadParams = {
    Bucket: BUCKET_NAME,
    Key: fileName,
    Body: file.buffer,
    ContentType: file.mimetype,
  };

  try {
    await s3Client.send(new PutObjectCommand(uploadParams));
    // Save to DB
    const result = await pool.query(
      'INSERT INTO uploaded_files (file_name, file_path, file_type, uploaded_by) VALUES ($1, $2, $3, $4) RETURNING *',
      [file.originalname, fileName, file.mimetype, 1] // Assuming admin id 1
    );
    res.json({ file: result.rows[0] });
  } catch (error) {
    console.error(error);
    res.status(500).json({ error: 'Upload failed' });
  }
});

// Serve frontend
app.use(express.static(path.join(process.cwd(), 'dist')));

app.get('*', (req, res) => {
  res.sendFile(path.join(process.cwd(), 'dist', 'index.html'));
});

const PORT = process.env.PORT || 3000;
app.listen(PORT, () => {
  console.log(`Server running on port ${PORT}`);
});