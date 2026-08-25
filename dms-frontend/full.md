{
  "name": "dms-frontend",
  "version": "1.0.0",
  "private": true,
  "scripts": {
    "dev": "next dev",
    "build": "next build",
    "start": "next start"
  },
  "dependencies": {
    "next": "15.3.3",
    "react": "19.0.0",
    "react-dom": "19.0.0",
    "@tanstack/react-query": "^5.51.1",
    "lucide-react": "^0.511.0",
    "recharts": "^2.15.3",
    "react-dropzone": "^14.3.8",
    "date-fns": "^4.1.0",
    "react-hook-form": "^7.52.1"
  },
  "devDependencies": {
    "nodemon": "^3.1.3"
  },
  "engines": {
    "node": ">=18.0.0"
  }
}
NEXT_PUBLIC_API_URL=http://localhost:5004
// src/middleware.js
import { NextResponse } from 'next/server';

const PUBLIC_PATHS = ['/login'];

// These must match the actual folder structure:
// (superadmin)/dashboard → /dashboard
// (admin)/admin/dashboard → /admin/dashboard
// (employee)/employee/dashboard → /employee/dashboard
const ROLE_HOME = {
  SUPER_ADMIN:  '/dashboard',
  CLIENT_ADMIN: '/admin/dashboard',
  EMPLOYEE:     '/employee/dashboard',
};

export function middleware(request) {
  const { pathname } = request.nextUrl;
  const token = request.cookies.get('dms_token')?.value;

  if (PUBLIC_PATHS.some(p => pathname.startsWith(p))) {
    if (token) {
      try {
        const payload = JSON.parse(atob(token.split('.')[1]));
        const home = ROLE_HOME[payload.role] || '/login';
        if (pathname === '/login') return NextResponse.redirect(new URL(home, request.url));
      } catch {}
    }
    return NextResponse.next();
  }

  if (!token) return NextResponse.redirect(new URL('/login', request.url));

  try {
    const payload = JSON.parse(atob(token.split('.')[1]));
    const now = Math.floor(Date.now() / 1000);
    if (payload.exp && payload.exp < now) {
      const res = NextResponse.redirect(new URL('/login', request.url));
      res.cookies.delete('dms_token');
      return res;
    }

    // Role-based path guards
    if (pathname.startsWith('/dashboard') && payload.role !== 'SUPER_ADMIN') {
      return NextResponse.redirect(new URL(ROLE_HOME[payload.role] || '/login', request.url));
    }

    if (pathname.startsWith('/admin') && !['CLIENT_ADMIN', 'SUPER_ADMIN'].includes(payload.role)) {
      return NextResponse.redirect(new URL('/employee/dashboard', request.url));
    }

    if (pathname.startsWith('/employee') && payload.role === 'SUPER_ADMIN') {
      return NextResponse.redirect(new URL('/dashboard', request.url));
    }
    if (pathname.startsWith('/employee') && payload.role === 'CLIENT_ADMIN') {
      return NextResponse.redirect(new URL('/admin/dashboard', request.url));
    }
  } catch {
    const res = NextResponse.redirect(new URL('/login', request.url));
    res.cookies.delete('dms_token');
    return res;
  }

  return NextResponse.next();
}

export const config = {
  matcher: ['/((?!_next/static|_next/image|favicon.ico).*)'],
};
// src/lib/api.js — Central API layer with auto token refresh
const BASE = process.env.NEXT_PUBLIC_API_URL || 'http://localhost:5004';

// ── Token helpers ──────────────────────────────────────────────────────────────
function getToken() {
  if (typeof document === 'undefined') return null;
  const m = document.cookie.match(/dms_token=([^;]+)/);
  return m ? decodeURIComponent(m[1]) : null;
}

function setToken(token) {
  document.cookie = `dms_token=${encodeURIComponent(token)}; path=/; max-age=${7*24*3600}; SameSite=Lax`;
}

function clearToken() {
  document.cookie = 'dms_token=; path=/; max-age=0';
}

function isTokenExpiringSoon(token) {
  try {
    const { exp } = JSON.parse(atob(token.split('.')[1]));
    return exp - Math.floor(Date.now() / 1000) < 3600;
  } catch { return false; }
}

let refreshPromise = null;

async function ensureFreshToken() {
  const token = getToken();
  if (!token || !isTokenExpiringSoon(token)) return token;
  if (!refreshPromise) {
    refreshPromise = fetch(`${BASE}/api/auth/refresh`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${token}` },
    })
      .then(r => r.json())
      .then(d => { if (d.token) setToken(d.token); return d.token || token; })
      .catch(() => token)
      .finally(() => { refreshPromise = null; });
  }
  return refreshPromise;
}

// ── Core request ──────────────────────────────────────────────────────────────
async function request(method, path, body, isFormData = false) {
  const token = await ensureFreshToken();
  const headers = {};
  if (token) headers['Authorization'] = `Bearer ${token}`;
  if (!isFormData) headers['Content-Type'] = 'application/json';

  const res = await fetch(`${BASE}${path}`, {
    method,
    headers,
    body: isFormData ? body : (body ? JSON.stringify(body) : undefined),
  });

  const data = await res.json().catch(() => ({}));

  // 401/403 on NON-login routes = session expired → redirect
  // On LOGIN routes, just throw the error normally so the login page can handle it
  if ((res.status === 401 || res.status === 403) && !path.includes('/auth/')) {
    clearToken();
    if (typeof window !== 'undefined') window.location.href = '/login';
    throw new Error(data.error || 'Session expired');
  }

  if (!res.ok) throw new Error(data.error || `Request failed (${res.status})`);
  return data;
}

const get   = (p)     => request('GET',    p);
const post  = (p, b)  => request('POST',   p, b);
const patch = (p, b)  => request('PATCH',  p, b);
const del   = (p)     => request('DELETE', p);

// ── Auth ──────────────────────────────────────────────────────────────────────
export const loginSuperAdmin  = (b) => post('/api/auth/superadmin/login', b);
export const loginClient      = (b) => post('/api/auth/login', b);
export const refreshToken     = ()  => post('/api/auth/refresh');
export const logoutApi        = ()  => post('/api/auth/logout');

// ── Dashboard ─────────────────────────────────────────────────────────────────
export const getDashboardSystem  = ()   => get('/api/dashboard/system');
export const getDashboardClient  = ()   => get('/api/dashboard/client');
export const getDashboardById    = (id) => get(`/api/dashboard/client/${id}`);

// ── Clients (SA) ──────────────────────────────────────────────────────────────
export const getClients          = ()        => get('/api/superadmin/clients');
export const getClient           = (id)      => get(`/api/superadmin/clients/${id}`);
export const createClient        = (b)       => post('/api/superadmin/clients', b);
export const updateClient        = (id, b)   => patch(`/api/superadmin/clients/${id}`, b);
export const deleteClient        = (id)      => del(`/api/superadmin/clients/${id}`);
export const toggleClientStatus  = (id)      => patch(`/api/superadmin/clients/${id}/status`);
export const upgradeStorage      = (id, b)   => patch(`/api/superadmin/clients/${id}/storage`, b);
export const changeSubscription  = (id, b)   => patch(`/api/superadmin/clients/${id}/subscription`, b);
export const updatePermissions   = (id, b)   => patch(`/api/superadmin/clients/${id}/permissions`, b);
export const getSubscriptionLogs = (id)      => get(`/api/superadmin/clients/${id}/subscription-logs`);
export const getClientDisplays   = (id)      => get(`/api/superadmin/clients/${id}/displays`);
export const getClientUsers      = (id)      => get(`/api/superadmin/clients/${id}/users`);

// ── Storage (SA) ──────────────────────────────────────────────────────────────
export const getStorageOverview  = ()   => get('/api/storage/overview');
export const getClientStorage    = (id) => get(`/api/storage/client/${id}`);

// ── Users ─────────────────────────────────────────────────────────────────────
export const getUsers            = ()        => get('/api/users');
export const getUser             = (id)      => get(`/api/users/${id}`);
export const createUser          = (b)       => post('/api/users', b);
export const updateUser          = (id, b)   => patch(`/api/users/${id}`, b);
export const deleteUser          = (id)      => del(`/api/users/${id}`);
export const toggleUserStatus    = (id)      => patch(`/api/users/${id}/toggle-status`);
export const changeUserPassword  = (id, b)   => patch(`/api/users/${id}/password`, b);

// ── Displays ──────────────────────────────────────────────────────────────────
export const getDisplays          = ()        => get('/api/displays');
export const getDisplay           = (id)      => get(`/api/displays/${id}`);
export const getDisplayStatus     = (id)      => get(`/api/displays/${id}/status`);
export const createDisplay        = (b)       => post('/api/displays', b);
export const updateDisplay        = (id, b)   => patch(`/api/displays/${id}`, b);
export const setVolume            = (id, b)   => patch(`/api/displays/${id}/volume`, b);
export const resetDisplayPassword = (id, b)   => patch(`/api/displays/${id}/reset-password`, b);
export const deleteDisplay        = (id)      => del(`/api/displays/${id}`);

// ── Production Lines ──────────────────────────────────────────────────────────
export const getLines            = ()        => get('/api/production-lines');
export const getLine             = (id)      => get(`/api/production-lines/${id}`);
export const createLine          = (b)       => post('/api/production-lines', b);
export const updateLine          = (id, b)   => patch(`/api/production-lines/${id}`, b);
export const deleteLine          = (id)      => del(`/api/production-lines/${id}`);
export const toggleActiveLine    = (id)      => patch(`/api/production-lines/${id}/active`);
export const updateLineDisplays  = (id, b)   => patch(`/api/production-lines/${id}/displays`, b);
export const updateTvOrder       = (id, b)   => patch(`/api/production-lines/${id}/tv-order`, b);

// ── Media Bucket ──────────────────────────────────────────────────────────────
export const getFolders          = ()           => get('/api/media/folders');
export const getFolderFiles      = (name)       => get(`/api/media/folders/${encodeURIComponent(name)}`);
export const deleteFolder        = (name)       => del(`/api/media/folders/${encodeURIComponent(name)}`);
export const renameFolder        = (name, b)    => patch(`/api/media/folders/${encodeURIComponent(name)}/rename`, b);
export const deleteMediaFile     = (id)         => del(`/api/media/${id}`);
export const reorderFiles        = (b)          => patch('/api/media/sequence', b);

export const uploadFiles = (folderName, files) => {
  const token = getToken();
  const form = new FormData();
  form.append('folder_name', folderName);
  files.forEach(f => form.append('files', f));
  return fetch(`${BASE}/api/media/upload`, {
    method: 'POST',
    headers: token ? { Authorization: `Bearer ${token}` } : {},
    body: form,
  }).then(async r => {
    const d = await r.json();
    if (!r.ok) throw new Error(d.error || 'Upload failed');
    return d;
  });
};

// ── Media Content ─────────────────────────────────────────────────────────────
export const getContent          = ()        => get('/api/media-content');
export const getContentById      = (id)      => get(`/api/media-content/${id}`);
export const getContentFiles     = (id)      => get(`/api/media-content/${id}/files`);
export const setDuration         = (id, b)   => patch(`/api/media-content/${id}/duration`, b);
export const setFileSequence     = (fid, b)  => patch(`/api/media-content/file/${fid}/sequence`, b);
export const deleteContentFile   = (fid)     => del(`/api/media-content/file/${fid}`);

export const directUpload = (formData) => {
  const token = getToken();
  return fetch(`${BASE}/api/media-content/direct-upload`, {
    method: 'POST',
    headers: token ? { Authorization: `Bearer ${token}` } : {},
    body: formData,
  }).then(async r => {
    const d = await r.json();
    if (!r.ok) throw new Error(d.error || 'Upload failed');
    return d;
  });
};

// ── Publish ───────────────────────────────────────────────────────────────────
export const publishContent      = (b)   => post('/api/publish', b);
export const unpublishContent    = (b)   => post('/api/publish/unpublish', b);
export const getPublishStatus    = (id)  => get(`/api/publish/status/${id}`);

// ── Content Assignments ───────────────────────────────────────────────────────
export const getAssignments         = ()        => get('/api/content-assignments');
export const getAssignmentById      = (id)      => get(`/api/content-assignments/${id}`);
export const getAssignmentsByDisplay = (id)     => get(`/api/content-assignments/display/${id}`);
export const createAssignment       = (b)       => post('/api/content-assignments', b);
export const updateAssignment       = (id, b)   => patch(`/api/content-assignments/${id}`, b);
export const toggleAssignment       = (id)      => patch(`/api/content-assignments/${id}/toggle`);
export const deleteAssignment       = (id)      => del(`/api/content-assignments/${id}`);

// ── Display Errors (new) ──────────────────────────────────────────────────────
export const getDisplayErrors    = (id)  => get(`/api/displays/${id}/errors`);

// ── Profile (Client Admin self-service) ───────────────────────────────
export const getProfile          = ()    => get('/api/profile');
export const updateProfile       = (b)   => patch('/api/profile', b);

export const uploadClientLogo = (clientId, file) => {
  const token = getToken();
  const form = new FormData();
  form.append('logo', file);
  return fetch(`${BASE}/api/superadmin/clients/${clientId}/logo`, {
    method: 'POST',
    headers: token ? { Authorization: `Bearer ${token}` } : {},
    body: form,
  }).then(async r => {
    const d = await r.json();
    if (!r.ok) throw new Error(d.error || 'Upload failed');
    return d;
  });
};

export const uploadOwnLogo = (file) => {
  const token = getToken();
  const form = new FormData();
  form.append('logo', file);
  return fetch(`${BASE}/api/profile/logo`, {
    method: 'POST',
    headers: token ? { Authorization: `Bearer ${token}` } : {},
    body: form,
  }).then(async r => {
    const d = await r.json();
    if (!r.ok) throw new Error(d.error || 'Upload failed');
    return d;
  });
};

export const resetClientAdminPassword = (id, b) =>
  patch(`/api/superadmin/clients/${id}/reset-password`, b);

// ── Display limit (Feature 5) ─────────────────────────────────────────
export const getDisplayLimit    = ()  => get('/api/displays/limit');

// ── Assigned displays (Feature 6) ────────────────────────────────────
export const getAssignedDisplays = () => get('/api/production-lines/assigned');

// ── Activity Log (Phase 4) ────────────────────────────────────────────
export const getActivityLog = (limit = 100) => get(`/api/dashboard/activity?limit=${limit}`);

// ── Notifications ─────────────────────────────────────────────────────────────
export const getMyNotifications  = ()     => get('/api/notifications/my');
export const getUnreadCount      = ()     => get('/api/notifications/my/unread');
export const markNotifRead       = (id)   => patch(`/api/notifications/my/${id}/read`, {});
export const markAllNotifsRead   = ()     => patch('/api/notifications/my/read-all', {});
export const getAdminNotifs      = ()     => get('/api/notifications/admin');
export const createNotification  = (b)    => post('/api/notifications/admin', b);
export const deleteNotification  = (id)   => del(`/api/notifications/admin/${id}`);

// ── Display → Production Line lookup ─────────────────────────────────
export const getLineByDisplay = (displayId) => get(`/api/production-lines/by-display/${displayId}`);
export const getContentByLine = (lineId) => get(`/api/media-content/by-line/${lineId}`);
export const upgradeDisplays = (id, body) => patch(`/api/superadmin/clients/${id}/displays`, body);
// src/lib/auth.js
'use client';
import { createContext, useContext, useState, useCallback, useEffect } from 'react';

const AuthContext = createContext(null);

function parseToken(token) {
  try { return JSON.parse(atob(token.split('.')[1])); }
  catch { return null; }
}

function readCookie() {
  if (typeof document === 'undefined') return null;
  const m = document.cookie.match(/dms_token=([^;]+)/);
  return m ? m[1] : null;
}

export function AuthProvider({ children }) {
  const [user, setUser] = useState(null);

  useEffect(() => {
    const token = readCookie();
    if (token) {
      const payload = parseToken(token);
      if (payload) setUser(payload);
    }
  }, []);

  const login = useCallback((token) => {
    const payload = parseToken(token);
    if (!payload) return;
    const maxAge = 7 * 24 * 3600;
    document.cookie = `dms_token=${token}; path=/; max-age=${maxAge}; SameSite=Lax`;
    setUser(payload);
  }, []);

  const logout = useCallback(() => {
    document.cookie = 'dms_token=; path=/; max-age=0';
    setUser(null);
    window.location.href = '/login';
  }, []);

  return (
    <AuthContext.Provider value={{ user, login, logout }}>
      {children}
    </AuthContext.Provider>
  );
}

export const useAuth = () => {
  const ctx = useContext(AuthContext);
  if (!ctx) throw new Error('useAuth must be inside AuthProvider');
  return ctx;
};
// src/lib/utils.js
import { format, formatDistanceToNow, parseISO } from 'date-fns';

export const fmt = {
  date:     (d) => d ? format(parseISO(String(d)), 'MMM d, yyyy') : '—',
  dateTime: (d) => d ? format(parseISO(String(d)), 'MMM d, yyyy HH:mm') : '—',
  ago:      (d) => d ? formatDistanceToNow(parseISO(String(d)), { addSuffix: true }) : '—',
  bytes:    (mb) => mb >= 1024 ? `${(mb/1024).toFixed(1)} GB` : `${Number(mb).toFixed(0)} MB`,
  number:   (n) => n >= 1e6 ? `${(n/1e6).toFixed(1)}M` : n >= 1e3 ? `${(n/1e3).toFixed(1)}k` : String(n||0),
  pct:      (n) => `${Number(n||0).toFixed(1)}%`,
  currency: (n) => `₹${Number(n||0).toLocaleString('en-IN')}`,
};

export const daysLeft = (endDate) => {
  if (!endDate) return 0;
  const diff = new Date(endDate) - new Date();
  return Math.ceil(diff / 86400000);
};

export const subscriptionColor = (days) => {
  if (days <= 0)  return 'danger';
  if (days <= 7)  return 'warning';
  return 'success';
};

export const storageColor = (pct) => {
  if (pct >= 80) return 'danger';
  if (pct >= 60) return 'warning';
  return 'success';
};

export const cn = (...classes) => classes.filter(Boolean).join(' ');

export const initials = (name = '') =>
  name.split(' ').slice(0,2).map(w => w[0]).join('').toUpperCase();
// src/hooks/useApi.js
// Generic hook wrapping useQuery — adds loading/error/data in one call
'use client';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { useToast } from '../components/ui/Toast';

export function useApi(key, fn, options = {}) {
  return useQuery({ queryKey: Array.isArray(key) ? key : [key], queryFn: fn, ...options });
}

export function useMutate(fn, { successMsg, errorMsg, invalidate = [] } = {}) {
  const toast = useToast();
  const qc = useQueryClient();
  return useMutation({
    mutationFn: fn,
    onSuccess: () => {
      if (successMsg) toast(successMsg);
      invalidate.forEach(k => qc.invalidateQueries({ queryKey: Array.isArray(k) ? k : [k] }));
    },
    onError: (e) => toast(errorMsg || e.message, 'danger'),
  });
}
// src/hooks/useAuth.js
export { useAuth } from '../lib/auth';
// src/components/charts/LineChart.js
'use client';
import { LineChart as RC, Line, XAxis, YAxis, CartesianGrid, Tooltip, Legend, ResponsiveContainer } from 'recharts';

export function RevenueChart({ data = [] }) {
  const demo = data.length ? data : [
    {name:'Mon',sales:18000,views:30000},{name:'Tue',sales:22000,views:28000},
    {name:'Wed',sales:38050,views:42000},{name:'Thu',sales:29000,views:35000},
    {name:'Fri',sales:41000,views:48000},{name:'Sat',sales:35000,views:40000},
    {name:'Sun',sales:52000,views:55000},
  ];
  return (
    <ResponsiveContainer width="100%" height={240}>
      <RC data={demo}>
        <CartesianGrid strokeDasharray="3 3" stroke="var(--border)" vertical={false} />
        <XAxis dataKey="name" tick={{fontSize:12,fill:'var(--text-muted)'}} axisLine={false} tickLine={false} />
        <YAxis tick={{fontSize:12,fill:'var(--text-muted)'}} axisLine={false} tickLine={false} tickFormatter={v=>`${v/1000}k`} />
        <Tooltip contentStyle={{borderRadius:10,border:'1px solid var(--border)',boxShadow:'var(--shadow-md)'}} />
        <Legend iconType="circle" iconSize={8} />
        <Line type="monotone" dataKey="sales" stroke="var(--primary)" strokeWidth={2.5} dot={false} activeDot={{r:5}} name="Sales" />
        <Line type="monotone" dataKey="views" stroke="var(--secondary)" strokeWidth={2.5} dot={false} activeDot={{r:5}} name="Views" strokeDasharray="5 5" />
      </RC>
    </ResponsiveContainer>
  );
}
// src/components/layout/Header.js
'use client';
import { useState, useEffect, useRef } from 'react';
import { useRouter } from 'next/navigation';
import { Bell, Search, LogOut, ChevronDown, Monitor, Users, GitBranch, FolderOpen, Building, CheckCheck } from 'lucide-react';
import { useAuth } from '../../lib/auth';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { getProfile, getUnreadCount, getMyNotifications, markNotifRead, markAllNotifsRead } from '../../lib/api';

const BASE_URL = process.env.NEXT_PUBLIC_API_URL || 'http://localhost:5004';

// ── Universal Search ──────────────────────────────────────────────────────────
function useSearch(role) {
  const [q, setQ]             = useState('');
  const [results, setResults] = useState([]);

  const isClient = !!role && role !== 'SUPER_ADMIN';
  const isSA     = role === 'SUPER_ADMIN';

  const { data: displays } = useQuery({ queryKey:['displays', role], queryFn: async () => { const { getDisplays } = await import('../../lib/api'); return getDisplays(); }, enabled: isClient });
  const { data: users }    = useQuery({ queryKey:['users',    role], queryFn: async () => { const { getUsers }    = await import('../../lib/api'); return getUsers();    }, enabled: isClient });
  const { data: lines }    = useQuery({ queryKey:['lines',    role], queryFn: async () => { const { getLines }    = await import('../../lib/api'); return getLines();    }, enabled: isClient });
  const { data: folders }  = useQuery({ queryKey:['folders',  role], queryFn: async () => { const { getFolders }  = await import('../../lib/api'); return getFolders();  }, enabled: isClient });
  const { data: clients }  = useQuery({ queryKey:['clients',  role], queryFn: async () => { const { getClients }  = await import('../../lib/api'); return getClients();  }, enabled: isSA });

  useEffect(() => {
    if (!q.trim()) { setResults([]); return; }
    const lq = q.toLowerCase();
    const hits = [];
    if (isSA) {
      (clients?.clients||[]).forEach(c => {
        if (c.company_name?.toLowerCase().includes(lq) || c.admin_username?.toLowerCase().includes(lq))
          hits.push({ type:'Client', icon: Building, label: c.company_name, sub: c.admin_username, href: `/clients/${c.id}` });
      });
    } else {
      (displays?.displays||[]).forEach(d => {
        if (d.display_name?.toLowerCase().includes(lq) || d.display_number?.toLowerCase().includes(lq))
          hits.push({ type:'Display', icon: Monitor, label: d.display_name, sub: d.display_number, href: `/admin/displays/${d.id}` });
      });
      (users?.users||[]).forEach(u => {
        if (u.username?.toLowerCase().includes(lq))
          hits.push({ type:'User', icon: Users, label: u.username, sub: u.production_line_name||'No line', href: `/admin/users` });
      });
      (lines?.lines||[]).forEach(l => {
        if (l.production_line_name?.toLowerCase().includes(lq))
          hits.push({ type:'Line', icon: GitBranch, label: l.production_line_name, sub: `${l.display_count||0} displays`, href: `/admin/production-lines/${l.id}` });
      });
      (folders?.folders||[]).forEach(f => {
        if (f.folder_name?.toLowerCase().includes(lq))
          hits.push({ type:'Folder', icon: FolderOpen, label: f.folder_name, sub: `${f.file_count} files`, href: `/admin/media/${f.folder_name}` });
      });
    }
    setResults(hits.slice(0,8));
  }, [q, displays, users, lines, folders, clients, role, isSA]);

  return { q, setQ, results };
}

// ── Notification Bell ─────────────────────────────────────────────────────────
function NotificationBell({ user }) {
  const qc = useQueryClient();
  const [open, setOpen] = useState(false);
  const ref = useRef();

  const isSA     = user?.role === 'SUPER_ADMIN';
  const clientId = user?.client_id;

  const { data: countData } = useQuery({
    queryKey: ['notif-count', clientId],
    queryFn:  getUnreadCount,
    enabled:  !isSA && !!clientId,
    refetchInterval: 30_000,
  });
  const { data: notifsData } = useQuery({
    queryKey: ['notifications', clientId],
    queryFn:  getMyNotifications,
    enabled:  !isSA && !!clientId && open,
  });

  const unread    = Number(countData?.count || 0);
  const notifs    = notifsData?.notifications || [];

  const readMut = useMutation({
    mutationFn: markNotifRead,
    onSuccess: () => { qc.invalidateQueries({ queryKey: ['notif-count', clientId] }); qc.invalidateQueries({ queryKey: ['notifications', clientId] }); },
  });
  const readAllMut = useMutation({
    mutationFn: markAllNotifsRead,
    onSuccess: () => { qc.invalidateQueries({ queryKey: ['notif-count', clientId] }); qc.invalidateQueries({ queryKey: ['notifications', clientId] }); },
  });

  useEffect(() => {
    const handler = (e) => { if (!ref.current?.contains(e.target)) setOpen(false); };
    document.addEventListener('mousedown', handler);
    return () => document.removeEventListener('mousedown', handler);
  }, []);

  const TYPE_STYLE = {
    info:    { color:'var(--primary)',   bg:'var(--primary-10)',  icon:'ℹ️' },
    feature: { color:'#8B5CF6',          bg:'rgba(139,92,246,.1)', icon:'✨' },
    warning: { color:'var(--warning)',   bg:'var(--warning-10)',  icon:'⚠️' },
    urgent:  { color:'var(--danger)',    bg:'var(--danger-10)',   icon:'🚨' },
  };

  return (
    <div ref={ref} style={{ position:'relative' }}>
      <button
        onClick={() => setOpen(v => !v)}
        className="app-header__icon-btn"
        style={{ position:'relative' }}
      >
        <Bell size={18} />
        {!isSA && unread > 0 && (
          <div style={{
            position:'absolute', top:4, right:4,
            minWidth:16, height:16, borderRadius:99,
            background:'var(--danger)', color:'white',
            fontSize:10, fontWeight:800,
            display:'flex', alignItems:'center', justifyContent:'center',
            padding:'0 4px', border:'2px solid white',
          }}>
            {unread > 99 ? '99+' : unread}
          </div>
        )}
      </button>

      {open && !isSA && (
        <div style={{
          position:'absolute', top:'calc(100% + 8px)', right:0,
          width:360, maxHeight:480,
          background:'white', borderRadius:'var(--radius-lg)',
          boxShadow:'var(--shadow-lg)', border:'1px solid var(--border)',
          zIndex:200, overflow:'hidden', display:'flex', flexDirection:'column',
        }}>
          {/* Header */}
          <div style={{ padding:'14px 16px', borderBottom:'1px solid var(--border)', display:'flex', alignItems:'center', justifyContent:'space-between' }}>
            <div style={{ fontWeight:700, fontSize:15, color:'var(--text-heading)' }}>
              Notifications {unread > 0 && <span style={{ fontSize:12, color:'var(--primary)', fontWeight:600 }}>({unread} unread)</span>}
            </div>
            {unread > 0 && (
              <button onClick={() => readAllMut.mutate()}
                style={{ fontSize:12, color:'var(--primary)', fontWeight:600, background:'none', border:'none', cursor:'pointer', display:'flex', alignItems:'center', gap:4 }}>
                <CheckCheck size={13} /> Mark all read
              </button>
            )}
          </div>

          {/* List */}
          <div style={{ overflowY:'auto', flex:1 }}>
            {notifs.length === 0 ? (
              <div style={{ padding:32, textAlign:'center', color:'var(--text-muted)' }}>
                <div style={{ fontSize:32, marginBottom:8 }}>🔔</div>
                <div style={{ fontSize:14, fontWeight:600 }}>No notifications</div>
                <div style={{ fontSize:12, marginTop:4 }}>You're all caught up!</div>
              </div>
            ) : (
              notifs.map(n => {
                const style = TYPE_STYLE[n.type] || TYPE_STYLE.info;
                const isUnread = !n.is_read;
                return (
                  <div key={n.id}
                    onClick={() => !n.is_read && readMut.mutate(n.id)}
                    style={{
                      padding:'14px 16px',
                      borderBottom:'1px solid var(--border)',
                      background: isUnread ? `${style.bg}` : 'white',
                      cursor: isUnread ? 'pointer' : 'default',
                      transition:'background .15s',
                      display:'flex', gap:12,
                    }}
                    onMouseEnter={e => { if (isUnread) e.currentTarget.style.background = 'var(--bg-main)'; }}
                    onMouseLeave={e => { if (isUnread) e.currentTarget.style.background = style.bg; }}
                  >
                    {/* Type icon */}
                    <div style={{ fontSize:20, flexShrink:0, lineHeight:1, marginTop:2 }}>{style.icon}</div>
                    <div style={{ flex:1, minWidth:0 }}>
                      <div style={{ display:'flex', alignItems:'center', gap:8, marginBottom:4 }}>
                        <span style={{ fontWeight:700, fontSize:13, color:'var(--text-heading)' }}>{n.title}</span>
                        {isUnread && <span style={{ width:8, height:8, borderRadius:'50%', background: style.color, flexShrink:0 }} />}
                      </div>
                      <div style={{ fontSize:13, color:'var(--text-body)', lineHeight:1.5 }}>{n.message}</div>
                      <div style={{ fontSize:11, color:'var(--text-muted)', marginTop:6 }}>
                        {new Date(n.created_at).toLocaleDateString('en-IN', { day:'2-digit', month:'short', year:'numeric', hour:'2-digit', minute:'2-digit' })}
                      </div>
                    </div>
                  </div>
                );
              })
            )}
          </div>
        </div>
      )}

      {/* SA sees simple info panel */}
      {open && isSA && (
        <div style={{
          position:'absolute', top:'calc(100% + 8px)', right:0, width:280,
          background:'white', borderRadius:'var(--radius-lg)',
          boxShadow:'var(--shadow-lg)', border:'1px solid var(--border)',
          zIndex:200, padding:20, textAlign:'center',
        }}>
          <div style={{ fontSize:28, marginBottom:8 }}>📢</div>
          <div style={{ fontWeight:700, fontSize:14, color:'var(--text-heading)', marginBottom:4 }}>Send Notifications</div>
          <div style={{ fontSize:13, color:'var(--text-muted)', marginBottom:16 }}>Go to Notifications page to send messages to clients.</div>
          <a href="/notifications" style={{ color:'var(--primary)', fontWeight:700, fontSize:13 }}>Open Notifications →</a>
        </div>
      )}
    </div>
  );
}

// ── Main Header ───────────────────────────────────────────────────────────────
export default function Header() {
  const { user, logout } = useAuth();
  const router           = useRouter();
  const [searchFocus, setSearchFocus] = useState(false);
  const [userMenu,    setUserMenu]    = useState(false);
  const searchRef = useRef();
  const menuRef   = useRef();

  const { q, setQ, results } = useSearch(user?.role);

  const { data: profileData } = useQuery({
    queryKey: ['profile', user?.client_id],
    queryFn:  getProfile,
    enabled:  !!user && user.role !== 'SUPER_ADMIN',
    staleTime: 5 * 60 * 1000,
  });
  const clientProfile = profileData?.client;

  useEffect(() => {
    const handler = (e) => {
      if (!searchRef.current?.contains(e.target)) setSearchFocus(false);
      if (!menuRef.current?.contains(e.target))   setUserMenu(false);
    };
    document.addEventListener('mousedown', handler);
    return () => document.removeEventListener('mousedown', handler);
  }, []);

  if (!user) return null;

  const roleLabel   = user.role === 'SUPER_ADMIN' ? 'Super Admin' : user.role === 'CLIENT_ADMIN' ? 'Admin Panel' : 'Employee';
  const logoUrl     = user.role === 'SUPER_ADMIN' ? '/logo.png' : clientProfile?.company_logo ? `/api/logo?path=${encodeURIComponent(clientProfile.company_logo)}` : null;
  const companyName = user.role === 'SUPER_ADMIN' ? 'IOTtech Smart' : clientProfile?.company_name || user.username;
  const initial     = companyName.charAt(0).toUpperCase();

  const TYPE_COLORS = { Display:'var(--primary)', User:'var(--secondary)', Line:'#8B5CF6', Folder:'#F59E0B', Client:'#EC4899' };

  return (
    <header className="app-header" style={{ gap:16 }}>

      {/* LEFT: Logo + Company + Role */}
      {/* <div style={{ display:'flex', alignItems:'center', gap:12, flexShrink:0 }}>
        <div style={{ width:44, height:44, borderRadius:10, overflow:'hidden', flexShrink:0, display:'flex', alignItems:'center', justifyContent:'center', background:'var(--bg-main)' }}>
          {logoUrl ? (
            <img src={logoUrl} alt={companyName} style={{ width:'100%', height:'100%', objectFit:'contain' }}
              onError={e => { e.target.style.display='none'; e.target.nextSibling.style.display='flex'; }} />
          ) : null}
          <div style={{ display: logoUrl ? 'none' : 'flex', width:44, height:44, borderRadius:10, background:'var(--primary)', alignItems:'center', justifyContent:'center', color:'white', fontWeight:800, fontSize:18 }}>
            {initial}
          </div>
        </div>
        <div>
          <div style={{ fontWeight:700, fontSize:15, color:'var(--text-heading)', whiteSpace:'nowrap' }}>{companyName}</div>
          <div style={{ fontSize:11, color:'var(--primary)', fontWeight:600 }}>{roleLabel}</div>
        </div>
      </div> */}

      {/* CENTER: Universal Search */}
      <div ref={searchRef} style={{ flex:1, maxWidth:480, position:'relative' }}>
        <div style={{
          display:'flex', alignItems:'center', gap:8,
          padding:'0 14px', height:40,
          background:'var(--bg-main)',
          border:`1.5px solid ${searchFocus ? 'var(--primary)' : 'var(--border)'}`,
          borderRadius:99, transition:'border-color .18s',
        }}>
          <Search size={15} color="var(--text-muted)" style={{ flexShrink:0 }} />
          <input value={q} onChange={e => setQ(e.target.value)} onFocus={() => setSearchFocus(true)}
            placeholder="Search anything..."
            style={{ flex:1, border:'none', background:'transparent', fontSize:13, color:'var(--text-heading)', outline:'none' }} />
          {q && <button onClick={() => setQ('')} style={{ color:'var(--text-muted)', fontSize:16, lineHeight:1 }}>✕</button>}
        </div>
        {searchFocus && q.length > 0 && (
          <div style={{ position:'absolute', top:'calc(100% + 8px)', left:0, right:0, background:'white', borderRadius:'var(--radius-md)', boxShadow:'var(--shadow-lg)', border:'1px solid var(--border)', overflow:'hidden', zIndex:100 }}>
            {results.length === 0 ? (
              <div style={{ padding:'20px 16px', textAlign:'center', color:'var(--text-muted)', fontSize:13 }}>No results for "{q}"</div>
            ) : (
              <>
                <div style={{ padding:'8px 14px 4px', fontSize:11, fontWeight:600, color:'var(--text-muted)', textTransform:'uppercase', letterSpacing:'.06em' }}>
                  {results.length} result{results.length>1?'s':''}
                </div>
                {results.map((r,i) => (
                  <button key={i} onClick={() => { router.push(r.href); setQ(''); setSearchFocus(false); }}
                    style={{ display:'flex', alignItems:'center', gap:12, width:'100%', padding:'10px 14px', background:'transparent', transition:'background .12s' }}
                    onMouseEnter={e => e.currentTarget.style.background='var(--bg-main)'}
                    onMouseLeave={e => e.currentTarget.style.background='transparent'}>
                    <div style={{ width:32, height:32, borderRadius:8, background:`${TYPE_COLORS[r.type]}18`, display:'flex', alignItems:'center', justifyContent:'center', flexShrink:0 }}>
                      <r.icon size={15} color={TYPE_COLORS[r.type]} />
                    </div>
                    <div style={{ minWidth:0, textAlign:'left' }}>
                      <div style={{ fontSize:13, fontWeight:600, color:'var(--text-heading)', overflow:'hidden', textOverflow:'ellipsis', whiteSpace:'nowrap' }}>{r.label}</div>
                      <div style={{ fontSize:11, color:'var(--text-muted)' }}>{r.type} · {r.sub}</div>
                    </div>
                  </button>
                ))}
              </>
            )}
          </div>
        )}
      </div>

      {/* RIGHT: Bell + User */}
      <div style={{ display:'flex', alignItems:'center', gap:10, flexShrink:0 }}>

        {/* Live notification bell */}
        <NotificationBell user={user} />

        {/* User menu */}
        <div ref={menuRef} style={{ position:'relative' }}>
          <button onClick={() => setUserMenu(v => !v)}
            style={{ display:'flex', alignItems:'center', gap:10, padding:'6px 12px 6px 6px', border:'1px solid var(--border)', borderRadius:99, background:'white', cursor:'pointer', transition:'border-color .18s' }}
            onMouseEnter={e => e.currentTarget.style.borderColor='var(--primary)'}
            onMouseLeave={e => e.currentTarget.style.borderColor='var(--border)'}>
            <div style={{ width:30, height:30, borderRadius:'50%', background:'var(--primary)', display:'flex', alignItems:'center', justifyContent:'center', color:'white', fontWeight:700, fontSize:13, flexShrink:0 }}>
              {user.username?.charAt(0).toUpperCase()}
            </div>
            <div style={{ textAlign:'left' }}>
              <div style={{ fontSize:13, fontWeight:600, color:'var(--text-heading)', lineHeight:1.2 }}>{user.username}</div>
              <div style={{ fontSize:11, color:'var(--text-muted)', lineHeight:1.2 }}>{roleLabel}</div>
            </div>
            <ChevronDown size={14} color="var(--text-muted)" style={{ transition:'transform .18s', transform: userMenu?'rotate(180deg)':'none' }} />
          </button>
          {userMenu && (
            <div style={{ position:'absolute', top:'calc(100% + 8px)', right:0, background:'white', borderRadius:'var(--radius-md)', boxShadow:'var(--shadow-lg)', border:'1px solid var(--border)', minWidth:180, overflow:'hidden', zIndex:100 }}>
              <div style={{ padding:'12px 16px', borderBottom:'1px solid var(--border)' }}>
                <div style={{ fontSize:13, fontWeight:700, color:'var(--text-heading)' }}>{user.username}</div>
                <div style={{ fontSize:11, color:'var(--text-muted)', marginTop:2 }}>{roleLabel}</div>
              </div>
              <button onClick={logout}
                style={{ display:'flex', alignItems:'center', gap:10, width:'100%', padding:'12px 16px', color:'var(--danger)', fontSize:13, fontWeight:600, background:'transparent', transition:'background .12s' }}
                onMouseEnter={e => e.currentTarget.style.background='var(--danger-10)'}
                onMouseLeave={e => e.currentTarget.style.background='transparent'}>
                <LogOut size={15} /> Log out
              </button>
            </div>
          )}
        </div>
      </div>
    </header>
  );
}
// src/components/layout/MobileNav.js
'use client';
import { useState } from 'react';
import Link from 'next/link';
import { usePathname } from 'next/navigation';
import { useAuth } from '../../lib/auth';
import { Menu, X, LayoutDashboard, Users, Monitor, GitBranch, FolderOpen, FileVideo, Calendar, HardDrive, LogOut } from 'lucide-react';

const SA_NAV  = [
  { href:'/dashboard',                label:'Dashboard',        icon:LayoutDashboard },
  { href:'/clients',                  label:'Clients',          icon:Users },
  { href:'/storage',                  label:'Storage',          icon:HardDrive },
];
const CA_NAV  = [
  { href:'/admin/dashboard',          label:'Dashboard',        icon:LayoutDashboard },
  { href:'/admin/displays',           label:'Displays',         icon:Monitor },
  { href:'/admin/production-lines',   label:'Production Lines', icon:GitBranch },
  { href:'/admin/media',              label:'Media Bucket',     icon:FolderOpen },
  { href:'/admin/content',            label:'Content',          icon:FileVideo },
  { href:'/admin/assignments',        label:'Assignments',      icon:Calendar },
  { href:'/admin/users',              label:'Users',            icon:Users },
];
const EMP_NAV = [
  { href:'/employee/dashboard', label:'Dashboard',    icon:LayoutDashboard },
  { href:'/employee/media',     label:'Upload Media', icon:FolderOpen },
];

export default function MobileNav() {
  const [open, setOpen] = useState(false);
  const pathname = usePathname();
  const { user, logout } = useAuth();
  if (!user) return null;

  const nav = user.role === 'SUPER_ADMIN' ? SA_NAV
            : user.role === 'CLIENT_ADMIN' ? CA_NAV
            : EMP_NAV;

  const isActive = (href) =>
    pathname === href || (href.length > 1 && pathname.startsWith(href));

  return (
    <>
      <button
        onClick={() => setOpen(true)}
        className="mobile-menu-btn"
        style={{width:40,height:40,borderRadius:'var(--radius-sm)',border:'1px solid var(--border)',
          background:'white',alignItems:'center',justifyContent:'center',cursor:'pointer',display:'none'}}
      >
        <Menu size={20} color="var(--text-body)" />
      </button>

      {open && (
        <div onClick={() => setOpen(false)}
          style={{position:'fixed',inset:0,background:'rgba(0,0,0,.5)',zIndex:200,backdropFilter:'blur(2px)'}} />
      )}

      <div style={{
        position:'fixed',left:0,top:0,bottom:0,width:280,background:'white',
        zIndex:201,transform:open?'translateX(0)':'translateX(-100%)',
        transition:'transform .25s ease',display:'flex',flexDirection:'column',
        padding:'20px 16px',boxShadow:'var(--shadow-lg)',
      }}>
        <div style={{display:'flex',alignItems:'center',justifyContent:'space-between',marginBottom:24,paddingBottom:20,borderBottom:'1px solid var(--border)'}}>
          <div style={{display:'flex',alignItems:'center',gap:10}}>
            <div style={{width:36,height:36,borderRadius:'var(--radius-sm)',background:'var(--primary)',display:'flex',alignItems:'center',justifyContent:'center',color:'white',fontWeight:800}}>D</div>
            <span style={{fontWeight:700,fontSize:17,color:'var(--text-heading)'}}>DMS</span>
          </div>
          <button onClick={() => setOpen(false)} style={{width:32,height:32,borderRadius:'var(--radius-sm)',background:'var(--bg-main)',border:'none',cursor:'pointer',display:'flex',alignItems:'center',justifyContent:'center'}}>
            <X size={16} color="var(--text-muted)" />
          </button>
        </div>

        <nav style={{flex:1,display:'flex',flexDirection:'column',gap:2}}>
          {nav.map(({ href, label, icon: Icon }) => (
            <Link key={href} href={href} onClick={() => setOpen(false)}
              style={{display:'flex',alignItems:'center',gap:10,padding:'11px 12px',borderRadius:'var(--radius-sm)',
                fontWeight:500,fontSize:14,textDecoration:'none',transition:'all var(--transition)',
                background: isActive(href) ? 'var(--primary)' : 'transparent',
                color:      isActive(href) ? 'white' : 'var(--text-body)',
              }}>
              <Icon size={18} />{label}
            </Link>
          ))}
        </nav>

        <div style={{borderTop:'1px solid var(--border)',paddingTop:16,marginTop:16}}>
          <div style={{fontSize:13,color:'var(--text-muted)',marginBottom:10,padding:'0 12px'}}>{user.username} · {user.role}</div>
          <button onClick={logout} style={{display:'flex',alignItems:'center',gap:10,padding:'10px 12px',width:'100%',borderRadius:'var(--radius-sm)',border:'none',background:'var(--danger-10)',color:'var(--danger)',fontWeight:600,fontSize:14,cursor:'pointer'}}>
            <LogOut size={16} />Log out
          </button>
        </div>
      </div>

      <style>{`@media(max-width:768px){.mobile-menu-btn{display:flex!important}}`}</style>
    </>
  );
}
// src/components/layout/Sidebar.js
'use client';
import Link from 'next/link';
import Image from 'next/image';
import { usePathname } from 'next/navigation';
import { useAuth } from '../../lib/auth';
import { useQuery } from '@tanstack/react-query';
import { getProfile } from '../../lib/api';
import {
  LayoutDashboard, Users, Monitor, GitBranch, FolderOpen,
  FileVideo, Calendar, HardDrive, UserCircle, Bell, Activity,
} from 'lucide-react';

const BASE_URL = process.env.NEXT_PUBLIC_API_URL || 'http://localhost:5004';

const SA_NAV = [
  { href: '/dashboard',              label: 'Dashboard',        icon: LayoutDashboard },
  { href: '/clients',                label: 'Clients',          icon: Users },
  { href: '/notifications',          label: 'Notifications',    icon: Bell },
  { href: '/storage',                label: 'Storage',          icon: HardDrive },
];
const CA_NAV = [
  { href: '/admin/dashboard',        label: 'Dashboard',        icon: LayoutDashboard },
  { href: '/admin/displays',         label: 'Displays',         icon: Monitor },
  { href: '/admin/production-lines', label: 'Production Lines', icon: GitBranch },
  { href: '/admin/media',            label: 'Media Bucket',     icon: FolderOpen },
  { href: '/admin/content',          label: 'Publish Content',  icon: FileVideo },
  { href: '/admin/assignments',      label: 'Upload Content',   icon: Calendar },
  { href: '/admin/users',            label: 'Users',            icon: Users },
  { href: '/admin/activity',          label: 'Activity Log',     icon: Activity },
  { href: '/admin/profile',          label: 'Profile',          icon: UserCircle },
];
const EMP_NAV = [
  { href: '/employee/dashboard',   label: 'Dashboard',       icon: LayoutDashboard },
  { href: '/employee/media',       label: 'Upload Media',    icon: FolderOpen },
  { href: '/employee/media-bucket',label: 'Media Bucket',    icon: FolderOpen },
  { href: '/employee/publish',     label: 'Publish Content', icon: FileVideo },
  { href: '/employee/assignments', label: 'Upload Content',  icon: Calendar },
];

export default function Sidebar() {
  const pathname = usePathname();
  const { user } = useAuth();

  const { data: profileData } = useQuery({
    queryKey: ['profile', user?.client_id],
    queryFn:  getProfile,
    enabled:  !!user && user.role !== 'SUPER_ADMIN',
    staleTime: 5 * 60 * 1000,
  });
  const clientProfile = profileData?.client;

  if (!user) return null;

  const nav = user.role === 'SUPER_ADMIN' ? SA_NAV
            : user.role === 'CLIENT_ADMIN' ? CA_NAV
            : EMP_NAV;

  const isActive = (href) => {
    // Exact match OR starts-with for sub-pages (e.g. /admin/displays/123)
    // BUT use exact match when href could be a prefix of another nav item
    if (pathname === href) return true;
    // Avoid /employee/media matching /employee/media-bucket
    if (href.length > 1 && pathname.startsWith(href)) {
      // Only match if the next character is '/' or end of string
      const next = pathname[href.length];
      return next === '/' || next === undefined;
    }
    return false;
  };

  const renderLogo = () => {
    // ── Super Admin: show company logo full-width ─────────────────────
    if (user.role === 'SUPER_ADMIN') {
      return (
        <div style={{
          padding: '4px 4px 20px',
          borderBottom: '1px solid var(--border)',
          marginBottom: 20,
        }}>
          <img
            src="/logo.png"
            alt="Company Logo"
            style={{
              width: '100%',
              maxHeight: 56,
              objectFit: 'contain',
              objectPosition: 'left center',
            }}
            onError={e => {
              // Fallback if logo.png missing
              e.target.style.display = 'none';
              e.target.nextSibling.style.display = 'flex';
            }}
          />
          {/* Fallback */}
          <div style={{ display:'none', alignItems:'center', gap:10 }}>
            <div style={{ width:38, height:38, borderRadius:'var(--radius-sm)', background:'var(--primary)', display:'flex', alignItems:'center', justifyContent:'center', color:'white', fontWeight:800, fontSize:18 }}>D</div>
            <span style={{ fontWeight:700, fontSize:18, color:'var(--text-heading)' }}>DMS</span>
          </div>
        </div>
      );
    }

    // ── Client Admin / Employee: show uploaded logo or company initial ──
    const rawLogo     = clientProfile?.company_logo;
    const companyName = clientProfile?.company_name || user.username;
    const initial     = companyName.charAt(0).toUpperCase();

    // Use Next.js API proxy to avoid cross-origin image blocking
    // /api/logo?path=/uploads/logos/client_4.png serves from same origin (localhost:3000)
    const logoUrl = rawLogo
      ? `/api/logo?path=${encodeURIComponent(rawLogo)}`
      : null;

    if (logoUrl) {
      return (
        <div style={{
          padding: '4px 4px 20px',
          borderBottom: '1px solid var(--border)',
          marginBottom: 20,
        }}>
          {/* Full-width logo — like SA logo */}
          <img
            src={logoUrl}
            alt={companyName}
            style={{
              width: '100%',
              maxHeight: 56,
              objectFit: 'contain',
              objectPosition: 'left center',
            }}
            onError={e => {
              // If image fails to load, show fallback with initial + name
              e.target.style.display = 'none';
              e.target.nextSibling.style.display = 'flex';
            }}
          />
          {/* Fallback shown when image fails */}
          <div style={{ display:'none', alignItems:'center', gap:10 }}>
            <div style={{ width:38, height:38, borderRadius:'var(--radius-sm)', background:'var(--primary)', display:'flex', alignItems:'center', justifyContent:'center', color:'white', fontWeight:800, fontSize:16, flexShrink:0 }}>
              {initial}
            </div>
            <div style={{ minWidth:0 }}>
              <div style={{ fontWeight:700, fontSize:14, color:'var(--text-heading)', overflow:'hidden', textOverflow:'ellipsis', whiteSpace:'nowrap' }}>{companyName}</div>
              <div style={{ fontSize:11, color:'var(--text-muted)' }}>{user.role === 'CLIENT_ADMIN' ? 'Admin Panel' : 'Employee'}</div>
            </div>
          </div>
        </div>
      );
    }

    // No logo uploaded — show initial + company name
    return (
      <div style={{
        display: 'flex',
        alignItems: 'center',
        gap: 10,
        padding: '0 4px 20px',
        borderBottom: '1px solid var(--border)',
        marginBottom: 20,
      }}>
        <div style={{
          width: 38, height: 38,
          borderRadius: 'var(--radius-sm)',
          background: 'var(--primary)',
          display: 'flex', alignItems: 'center', justifyContent: 'center',
          color: 'white', fontWeight: 800, fontSize: 16, flexShrink: 0,
        }}>
          {initial}
        </div>
        <div style={{ minWidth: 0 }}>
          <div style={{ fontWeight:700, fontSize:14, color:'var(--text-heading)', overflow:'hidden', textOverflow:'ellipsis', whiteSpace:'nowrap' }}>
            {companyName}
          </div>
          <div style={{ fontSize:11, color:'var(--text-muted)' }}>
            {user.role === 'CLIENT_ADMIN' ? 'Admin Panel' : 'Employee'}
          </div>
        </div>
      </div>
    );
  };

  return (
    <aside className="sidebar">
      {renderLogo()}

      <div style={{ fontSize:11, fontWeight:600, textTransform:'uppercase', letterSpacing:'.08em', color:'var(--text-muted)', padding:'0 12px', marginBottom:8 }}>
        MENU
      </div>

      <nav className="sidebar__nav">
        {nav.map(({ href, label, icon: Icon }) => (
          <Link
            key={href}
            href={href}
            className={`sidebar__item${isActive(href) ? ' sidebar__item--active' : ''}`}
          >
            <Icon size={18} />
            {label}
          </Link>
        ))}
      </nav>

      <div className="sidebar__footer">
        <div className="sidebar__promo">
          <h4>
            {user.role === 'SUPER_ADMIN' ? '🔐 Super Admin'
           : user.role === 'CLIENT_ADMIN' ? '🏢 Admin Panel'
           : '👤 Employee'}
          </h4>
          <div style={{ fontSize:12, opacity:.85, marginTop:4 }}>{user.username}</div>
        </div>
        {/* Logout moved to header top-right */}
      </div>
    </aside>
  );
}
// src/components/ui/Avatar.js
import { initials } from '../../lib/utils';
export default function Avatar({ name='?', size='md', src }) {
  if (src) return <img src={src} alt={name} className={`avatar avatar--${size}`} style={{objectFit:'cover'}} />;
  return <div className={`avatar avatar--${size}`}>{initials(name)}</div>;
}
// src/components/ui/Badge.js
export default function Badge({ children, variant='primary', dot }) {
  return (
    <span className={`badge badge--${variant}`}>
      {dot && <span className="badge__dot" />}
      {children}
    </span>
  );
}
// src/components/ui/Button.js
import { Spinner } from './Spinner';
export default function Button({ children, variant='primary', size='', loading, className='', ...props }) {
  return (
    <button
      className={`btn btn--${variant}${size?` btn--${size}`:''} ${loading?'btn--loading':''} ${className}`}
      disabled={loading || props.disabled}
      {...props}
    >
      {loading ? <Spinner size="sm" white={variant==='primary'} /> : null}
      {children}
    </button>
  );
}
// src/components/ui/Card.js
export default function Card({ children, title, subtitle, action, flat, style, className='' }) {
  return (
    <div className={`card${flat?' card--flat':''} ${className}`} style={style}>
      {(title || action) && (
        <div className="card__header">
          <div>
            {title && <div className="card__title">{title}</div>}
            {subtitle && <div className="card__subtitle">{subtitle}</div>}
          </div>
          {action}
        </div>
      )}
      {children}
    </div>
  );
}
// src/components/ui/ConfirmModal.js
import Modal from './Modal';
import Button from './Button';
import { AlertTriangle } from 'lucide-react';
export default function ConfirmModal({ open, onClose, onConfirm, title='Are you sure?', message, loading }) {
  return (
    <Modal open={open} onClose={onClose} title={title} size="sm"
      footer={<>
        <Button variant="secondary" onClick={onClose}>Cancel</Button>
        <Button variant="danger" loading={loading} onClick={onConfirm}>Delete</Button>
      </>}
    >
      <div style={{display:'flex',flexDirection:'column',alignItems:'center',gap:12,padding:'8px 0 0',textAlign:'center'}}>
        <div style={{width:52,height:52,borderRadius:'50%',background:'var(--danger-10)',display:'flex',alignItems:'center',justifyContent:'center'}}>
          <AlertTriangle size={24} color="var(--danger)" />
        </div>
        <p style={{color:'var(--text-body)',fontSize:14,lineHeight:1.6}}>{message||'This action cannot be undone.'}</p>
      </div>
    </Modal>
  );
}
// src/components/ui/Input.js
'use client';
import { useState } from 'react';
import { Eye, EyeOff } from 'lucide-react';

export function Field({ label, hint, error, children }) {
  return (
    <div className="field">
      {label && <label className="field__label">{label}</label>}
      {children}
      {hint && !error && <span className="field__hint">{hint}</span>}
      {error && <span className="field__error">{error}</span>}
    </div>
  );
}

export function Input({ error, type, style, ...props }) {
  const [show, setShow] = useState(false);
  const isPassword = type === 'password';

  return (
    <div style={{ position:'relative', width:'100%' }}>
      <input
        type={isPassword ? (show ? 'text' : 'password') : type}
        className={`input${error ? ' input--error' : ''}`}
        style={{ ...style, paddingRight: isPassword ? 44 : undefined }}
        {...props}
      />
      {isPassword && (
        <button
          type="button"
          tabIndex={-1}
          onClick={() => setShow(v => !v)}
          style={{
            position:'absolute', right:12, top:'50%',
            transform:'translateY(-50%)',
            background:'none', border:'none', cursor:'pointer',
            color:'var(--text-muted)', display:'flex',
            alignItems:'center', padding:4,
          }}
        >
          {show ? <EyeOff size={16} /> : <Eye size={16} />}
        </button>
      )}
    </div>
  );
}

export function Select({ error, children, ...props }) {
  return (
    <select className={`input${error ? ' input--error' : ''}`} {...props}>
      {children}
    </select>
  );
}

export function Textarea({ error, ...props }) {
  return <textarea className={`input${error ? ' input--error' : ''}`} {...props} />;
}// src/components/ui/Modal.js
'use client';
import { useEffect } from 'react';
import { X } from 'lucide-react';

export default function Modal({ open, onClose, title, children, footer, size = '' }) {
  useEffect(() => {
    if (open) document.body.style.overflow = 'hidden';
    else document.body.style.overflow = '';
    return () => { document.body.style.overflow = ''; };
  }, [open]);

  if (!open) return null;

  return (
    <div className="modal-overlay" onClick={e => { if (e.target === e.currentTarget) onClose(); }}>
      <div className={`modal${size ? ` modal--${size}` : ''}`}>
        <div className="modal__header">
          <span className="modal__title">{title}</span>
          <button className="modal__close" onClick={onClose}><X size={16} /></button>
        </div>
        <div className="modal__body">{children}</div>
        {footer && <div className="modal__footer">{footer}</div>}
      </div>
    </div>
  );
}
// src/components/ui/Pagination.js
'use client';

export default function Pagination({ page, totalPages, total, pageSize, onPage }) {
  if (totalPages <= 1) return null;

  const from = (page - 1) * pageSize + 1;
  const to   = Math.min(page * pageSize, total);

  // Build page numbers to show (max 7 buttons)
  const pages = [];
  if (totalPages <= 7) {
    for (let i = 1; i <= totalPages; i++) pages.push(i);
  } else if (page <= 4) {
    pages.push(1,2,3,4,5,'...',totalPages);
  } else if (page >= totalPages - 3) {
    pages.push(1,'...',totalPages-4,totalPages-3,totalPages-2,totalPages-1,totalPages);
  } else {
    pages.push(1,'...',page-1,page,page+1,'...',totalPages);
  }

  const btn = (label, onClick, active = false, disabled = false) => (
    <button
      key={label}
      onClick={onClick}
      disabled={disabled}
      style={{
        minWidth: 32, height: 32, padding: '0 8px',
        borderRadius: 'var(--radius-sm)',
        border: active ? 'none' : '1px solid var(--border)',
        background: active ? 'var(--primary)' : disabled ? 'var(--bg-main)' : 'white',
        color: active ? 'white' : disabled ? 'var(--text-muted)' : 'var(--text-body)',
        fontSize: 13, fontWeight: active ? 700 : 500,
        cursor: disabled ? 'default' : 'pointer',
        transition: 'all .15s',
      }}
    >
      {label}
    </button>
  );

  return (
    <div style={{
      display: 'flex', alignItems: 'center', justifyContent: 'space-between',
      paddingTop: 16, marginTop: 8,
      borderTop: '1px solid var(--border)',
      flexWrap: 'wrap', gap: 8,
    }}>
      <span style={{ fontSize: 13, color: 'var(--text-muted)' }}>
        Showing <strong>{from}</strong>–<strong>{to}</strong> of <strong>{total}</strong>
      </span>
      <div style={{ display: 'flex', gap: 4, alignItems: 'center' }}>
        {btn('←', () => onPage(page - 1), false, page === 1)}
        {pages.map((p, i) =>
          p === '...'
            ? <span key={`e${i}`} style={{ padding: '0 4px', color: 'var(--text-muted)', fontSize: 13 }}>…</span>
            : btn(p, () => onPage(p), p === page)
        )}
        {btn('→', () => onPage(page + 1), false, page === totalPages)}
      </div>
    </div>
  );
}
// src/components/ui/ProgressBar.js
export default function ProgressBar({ value, max=100, size='md', variant }) {
  const pct = Math.min(100, Math.max(0, (value/max)*100));
  const auto = pct >= 80 ? 'danger' : pct >= 60 ? 'warning' : 'success';
  return (
    <div className={`progress progress--${size} progress--${variant||auto}`}>
      <div className="progress__bar" style={{width:`${pct}%`}} />
    </div>
  );
}
// src/components/ui/Spinner.js
export function Spinner({ size='', white }) {
  return <div className={`spinner${size?` spinner--${size}`:''}${white?' spinner--white':''}`} />;
}
// src/components/ui/StatCard.js
import { TrendingUp, TrendingDown } from 'lucide-react';
export default function StatCard({ icon: Icon, label, value, change, changeType='up', color='primary' }) {
  return (
    <div className="stat-card">
      <div className={`stat-card__icon stat-card__icon--${color}`}>
        {Icon && <Icon size={22} />}
      </div>
      <div className="stat-card__info">
        <div className="stat-card__label">{label}</div>
        <div className="stat-card__value">{value ?? '—'}</div>
        {change != null && (
          <div className={`stat-card__change stat-card__change--${changeType}`}>
            {changeType === 'up' ? <TrendingUp size={12} /> : <TrendingDown size={12} />}
            {change}
          </div>
        )}
      </div>
    </div>
  );
}
// src/components/ui/Toast.js
'use client';
import { createContext, useContext, useState, useCallback } from 'react';
import { CheckCircle, XCircle, AlertCircle, X } from 'lucide-react';

const ToastContext = createContext(null);

export function ToastProvider({ children }) {
  const [toasts, setToasts] = useState([]);

  const toast = useCallback((message, type = 'success') => {
    const id = Date.now();
    setToasts(t => [...t, { id, message, type }]);
    setTimeout(() => setToasts(t => t.filter(x => x.id !== id)), 4000);
  }, []);

  const icons = { success: CheckCircle, danger: XCircle, warning: AlertCircle };

  return (
    <ToastContext.Provider value={toast}>
      {children}
      <div className="toast-wrap">
        {toasts.map(t => {
          const Icon = icons[t.type] || CheckCircle;
          return (
            <div key={t.id} className={`toast toast--${t.type}`}>
              <Icon size={16} />
              <span style={{flex:1}}>{t.message}</span>
              <button onClick={() => setToasts(ts => ts.filter(x => x.id !== t.id))} style={{background:'none',color:'inherit',opacity:.7}}>
                <X size={14} />
              </button>
            </div>
          );
        })}
      </div>
    </ToastContext.Provider>
  );
}

export const useToast = () => {
  const ctx = useContext(ToastContext);
  if (!ctx) throw new Error('useToast must be inside ToastProvider');
  return ctx;
};
// src/components/ui/Toggle.js
export default function Toggle({ checked, onChange, label }) {
  return (
    <label style={{display:'flex',alignItems:'center',gap:10,cursor:'pointer'}}>
      <span className="toggle">
        <input type="checkbox" checked={checked} onChange={e=>onChange(e.target.checked)} />
        <span className="toggle__track" />
        <span className="toggle__thumb" />
      </span>
      {label && <span style={{fontSize:14,color:'var(--text-body)'}}>{label}</span>}
    </label>
  );
}
// src/components/AdminGuard.js
// Wraps admin-only pages — redirects employees away
'use client';
import { useEffect } from 'react';
import { useRouter } from 'next/navigation';
import { useAuth } from '../lib/auth';

export default function AdminGuard({ children }) {
  const { user } = useAuth();
  const router   = useRouter();

  useEffect(() => {
    if (user && user.role === 'EMPLOYEE') {
      router.replace('/employee/dashboard');
    }
  }, [user, router]);

  // While redirecting or no user — show nothing
  if (!user || user.role === 'EMPLOYEE') {
    return (
      <div style={{ display:'flex', alignItems:'center', justifyContent:'center', height:'60vh', flexDirection:'column', gap:12 }}>
        <div style={{ fontSize:48 }}>🔒</div>
        <div style={{ fontWeight:700, fontSize:18, color:'var(--text-heading)' }}>Access Denied</div>
        <p style={{ color:'var(--text-muted)', fontSize:14 }}>This page is only for admin users.</p>
      </div>
    );
  }

  return children;
}
// src/hooks/useApi.js
// Generic hook wrapping useQuery — adds loading/error/data in one call
'use client';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { useToast } from '../components/ui/Toast';

export function useApi(key, fn, options = {}) {
  return useQuery({ queryKey: Array.isArray(key) ? key : [key], queryFn: fn, ...options });
}

export function useMutate(fn, { successMsg, errorMsg, invalidate = [] } = {}) {
  const toast = useToast();
  const qc = useQueryClient();
  return useMutation({
    mutationFn: fn,
    onSuccess: () => {
      if (successMsg) toast(successMsg);
      invalidate.forEach(k => qc.invalidateQueries({ queryKey: Array.isArray(k) ? k : [k] }));
    },
    onError: (e) => toast(errorMsg || e.message, 'danger'),
  });
}
// src/hooks/useAuth.js
export { useAuth } from '../lib/auth';
// src/app/layout.js
import '../styles/globals.css';
import '../styles/layout.css';
import '../styles/components.css';
import { Providers } from './providers';

export const metadata = {
  title: 'DMS — Digital Signage Management',
  description: 'Multi-tenant digital signage control system',
};

export default function RootLayout({ children }) {
  return (
    <html lang="en" suppressHydrationWarning>
      <body suppressHydrationWarning>
        <Providers>{children}</Providers>
      </body>
    </html>
  );
}
// src/app/not-found.js
import Link from 'next/link';
export default function NotFound() {
  return (
    <div style={{minHeight:'100vh',display:'flex',flexDirection:'column',alignItems:'center',justifyContent:'center',textAlign:'center',padding:20,background:'var(--bg-main)'}}>
      <div style={{fontSize:80,marginBottom:16}}>📺</div>
      <h1 style={{fontSize:32,fontWeight:800,color:'var(--text-heading)',marginBottom:8}}>404 — Page not found</h1>
      <p style={{color:'var(--text-muted)',marginBottom:24}}>The page you&apos;re looking for doesn&apos;t exist.</p>
      <Link href="/login" style={{background:'var(--primary)',color:'white',padding:'10px 24px',borderRadius:'var(--radius-sm)',fontWeight:600,fontSize:14}}>Back to Login</Link>
    </div>
  );
}
// src/app/page.js
import { redirect } from 'next/navigation';
export default function RootPage() {
  redirect('/login');
}
// src/app/providers.js
'use client';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { useState } from 'react';
import { AuthProvider } from '../lib/auth';
import { ToastProvider } from '../components/ui/Toast';

export function Providers({ children }) {
  const [queryClient] = useState(() => new QueryClient({
    defaultOptions: {
      queries: {
        staleTime: 30_000,
        retry: 1,
        refetchOnWindowFocus: false,
      },
    },
  }));
  return (
    <QueryClientProvider client={queryClient}>
      <AuthProvider>
        <ToastProvider>
          {children}
        </ToastProvider>
      </AuthProvider>
    </QueryClientProvider>
  );
}
// src/app/login/page.js
'use client';
import { useState } from 'react';
import { useRouter } from 'next/navigation';
import { useAuth } from '../../lib/auth';
import { useToast } from '../../components/ui/Toast';
import { loginSuperAdmin, loginClient } from '../../lib/api';
import { Field, Input } from '../../components/ui/Input';
import Button from '../../components/ui/Button';
import { Tv, Shield, Users } from 'lucide-react';
// import { useState } from 'react';
import { Eye, EyeOff } from 'lucide-react';

const ROLE_HOME = {
  SUPER_ADMIN:  '/dashboard',
  CLIENT_ADMIN: '/admin/dashboard',
  EMPLOYEE:     '/employee/dashboard',
};

// Super admin username comes from env or defaults to 'superadmin'
const SA_USERNAME = process.env.NEXT_PUBLIC_SA_USERNAME || 'superadmin';

export default function LoginPage() {
  const { login }  = useAuth();
  const router     = useRouter();
  const toast      = useToast();
  const [form,     setForm]    = useState({ username: '', password: '' });
  const [loading,  setLoading] = useState(false);
  const [error,    setError]   = useState('');
  // ADD this state inside the component
const [showPw, setShowPw] = useState(false);

  const handleSubmit = async (e) => {
    e.preventDefault();
    setError('');
    setLoading(true);
    try {
      // Determine which login endpoint to call based on username
      // Super admin has a fixed username stored in .env — no guessing needed
      const isSuperAdmin = form.username.trim() === SA_USERNAME;
      const data = isSuperAdmin
        ? await loginSuperAdmin(form)
        : await loginClient(form);

      // At this point data is guaranteed to have token (api.js throws on error)
      login(data.token);
      toast('Welcome back, ' + data.user.username + '!');
      router.push(ROLE_HOME[data.user.role] || '/login');
    } catch (err) {
      // Show the actual error message from the server
      setError(err.message || 'Invalid credentials. Please check your username and password.');
    } finally {
      setLoading(false);
    }
  };

  const set = k => e => setForm(f => ({ ...f, [k]: e.target.value }));

  return (
    <div className="login-page">
      <div className="login-page__left">
        <div className="login-page__logo">📺</div>
        <h1>DMS</h1>
        <p>Digital Signage Management System — Control your displays from anywhere, anytime.</p>
        <div style={{display:'flex',gap:32,marginTop:48}}>
          {[
            { icon: Shield, label: 'Super Admin', desc: 'Manage clients' },
            { icon: Users,  label: 'Client Admin', desc: 'Manage displays' },
            { icon: Tv,     label: 'Employee',      desc: 'Upload content' },
          ].map(({ icon: Icon, label, desc }) => (
            <div key={label} style={{textAlign:'center',opacity:.9}}>
              <div style={{width:48,height:48,borderRadius:12,background:'rgba(255,255,255,.2)',display:'flex',alignItems:'center',justifyContent:'center',margin:'0 auto 8px'}}>
                <Icon size={22} color="white" />
              </div>
              <div style={{fontSize:13,fontWeight:600}}>{label}</div>
              <div style={{fontSize:11,opacity:.75}}>{desc}</div>
            </div>
          ))}
        </div>
      </div>

      <div className="login-page__right">
        <div className="login-card">
          <div className="login-card__header">
            <h2>Welcome back 👋</h2>
            <p>Enter your credentials to access the dashboard</p>
          </div>

          <form onSubmit={handleSubmit}>
            <div style={{display:'flex',flexDirection:'column',gap:16}}>
              <Field label="Username">
                <Input
                  type="text"
                  placeholder="Enter your username"
                  value={form.username}
                  onChange={set('username')}
                  required
                  autoFocus
                  autoComplete="username"
                />
              </Field>
           <Field label="Password">
  <div style={{ position:'relative' }}>
    <Input
      type={showPw ? 'text' : 'password'}
      placeholder="Enter your password"
      value={form.password}
      onChange={e => setForm(f => ({...f, password: e.target.value}))}
      style={{ paddingRight: 44 }}
    />
    <button
      type="button"
      onClick={() => setShowPw(v => !v)}
      style={{
        position:'absolute', right:12, top:'50%', transform:'translateY(-50%)',
        color:'var(--text-muted)', background:'none', border:'none',
        cursor:'pointer', display:'flex', alignItems:'center', padding:4,
      }}
    >
      {showPw ? <EyeOff size={16} /> : <Eye size={16} />}
    </button>
  </div>
</Field>

              {error && (
                <div style={{
                  background:'var(--danger-10)',
                  color:'var(--danger)',
                  padding:'10px 14px',
                  borderRadius:'var(--radius-sm)',
                  fontSize:13,
                  lineHeight:1.5,
                }}>
                  ⚠️ {error}
                </div>
              )}

              <Button
                type="submit"
                variant="primary"
                size="lg"
                loading={loading}
                style={{width:'100%',marginTop:8}}
              >
                {loading ? 'Signing in…' : 'Sign In'}
              </Button>
            </div>
          </form>

          <div style={{
            marginTop:32,
            padding:'14px 16px',
            background:'var(--bg-main)',
            borderRadius:'var(--radius-md)',
            fontSize:13,
            color:'var(--text-muted)',
            lineHeight:1.8,
          }}>
        
          </div>
        </div>
      </div>
    </div>
  );
}
// src/app/api/logo/route.js
// Proxies images from backend to avoid cross-origin blocking
// Allows: /uploads/logos/ (company logos) and /uploads/{dbname}/ (media files)

import { NextResponse } from 'next/server';

const BACKEND = process.env.NEXT_PUBLIC_API_URL || 'http://localhost:5004';

export async function GET(request) {
  const { searchParams } = new URL(request.url);
  const logoPath = searchParams.get('path');

  if (!logoPath) {
    return new NextResponse('Missing path', { status: 400 });
  }

  // Allow company logos AND media bucket files
  // Valid patterns:
  //   /uploads/logos/client_4.png
  //   /uploads/tata_db/folder/file.mp4
  //   /uploads/electrocon_db/promo/promo-001.jpg
  const isLogo  = logoPath.startsWith('/uploads/logos/');
  const isMedia = /^\/uploads\/[a-z0-9_]+\//.test(logoPath);

  if (!isLogo && !isMedia) {
    return new NextResponse('Forbidden', { status: 403 });
  }

  // Block path traversal attempts
  if (logoPath.includes('..') || logoPath.includes('//')) {
    return new NextResponse('Forbidden', { status: 403 });
  }

  try {
    const response = await fetch(`${BACKEND}${logoPath}`);

    if (!response.ok) {
      return new NextResponse('File not found', { status: 404 });
    }

    const buffer      = await response.arrayBuffer();
    const contentType = response.headers.get('content-type') || 'image/png';

    return new NextResponse(buffer, {
      headers: {
        'Content-Type':                contentType,
        'Cache-Control':               'public, max-age=3600',
        'Access-Control-Allow-Origin': '*',
      },
    });
  } catch (err) {
    return new NextResponse('Error fetching file', { status: 500 });
  }
}
// error.js — per route group error boundary
'use client';
import { useEffect } from 'react';
import Button from '../../components/ui/Button';
export default function ErrorPage({ error, reset }) {
  useEffect(() => { console.error(error); }, [error]);
  return (
    <div style={{display:'flex',flexDirection:'column',alignItems:'center',justifyContent:'center',minHeight:'60vh',textAlign:'center',gap:12}}>
      <div style={{fontSize:48}}>⚠️</div>
      <h2 style={{fontSize:20,fontWeight:700,color:'var(--text-heading)'}}>Something went wrong</h2>
      <p style={{color:'var(--text-muted)',fontSize:14,maxWidth:360}}>{error?.message || 'An unexpected error occurred'}</p>
      <Button variant="primary" onClick={reset}>Try Again</Button>
    </div>
  );
}
// src/app/(admin)/layout.js
import Sidebar from '../../components/layout/Sidebar';
import Header  from '../../components/layout/Header';
export default function AdminLayout({ children }) {
  return (
    <div className="app-shell">
      <Sidebar />
      <Header />
      <main className="page-main">{children}</main>
    </div>
  );
}
// src/app/(admin)/admin/activity/page.js
'use client';
import { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { useQueryClient } from '@tanstack/react-query';
import { getActivityLog } from '../../../../lib/api';
import { fmt } from '../../../../lib/utils';
import Card from '../../../../components/ui/Card';
import Badge from '../../../../components/ui/Badge';
import Button from '../../../../components/ui/Button';
import Pagination from '../../../../components/ui/Pagination';

const ACTION_META = {
  upload_file:    { icon:'📤', label:'Upload',        variant:'primary' },
  delete_file:    { icon:'🗑️', label:'Delete File',   variant:'danger'  },
  delete_folder:  { icon:'📁', label:'Delete Folder', variant:'danger'  },
  publish:        { icon:'📡', label:'Publish',       variant:'success' },
  unpublish:      { icon:'🔕', label:'Unpublish',     variant:'warning' },
  create_user:    { icon:'👤', label:'Create User',   variant:'primary' },
  delete_user:    { icon:'❌', label:'Delete User',   variant:'danger'  },
  create_display: { icon:'📺', label:'Add Display',   variant:'primary' },
  delete_display: { icon:'🗑️', label:'Del Display',  variant:'danger'  },
  create_line:    { icon:'🔗', label:'Create Line',   variant:'primary' },
  delete_line:    { icon:'❌', label:'Delete Line',   variant:'danger'  },
};

const ACTION_TYPES = ['all', ...Object.keys(ACTION_META)];

export default function ActivityPage() {
  const qc = useQueryClient();
  const [filter, setFilter] = useState('all');
  const [search, setSearch] = useState('');
  const [page,   setPage]   = useState(1);
  const PAGE_SIZE = 25;

  const { data, isLoading, refetch } = useQuery({
    queryKey:       ['activity-log-full'],
    queryFn:        () => getActivityLog(1000),
    refetchInterval: 30_000,
  });

  const logs = data?.logs || [];

  // Filter
  const allFiltered = logs.filter(log => {
    const matchType   = filter === 'all' || log.action_type === filter;
    const matchSearch = !search ||
      log.username?.toLowerCase().includes(search.toLowerCase()) ||
      log.detail?.toLowerCase().includes(search.toLowerCase());
    return matchType && matchSearch;
  });

  // Pagination
  const total      = allFiltered.length;
  const totalPages = Math.ceil(total / PAGE_SIZE);
  const paged      = allFiltered.slice((page - 1) * PAGE_SIZE, page * PAGE_SIZE);

  const handleFilter = (f) => { setFilter(f); setPage(1); };
  const handleSearch = (v) => { setSearch(v);  setPage(1); };

  return (
    <div>
      <div className="page-header">
        <div>
          <h2>Activity Log</h2>
          <p>Full audit trail of all user actions</p>
        </div>
        <Button variant="secondary" onClick={() => refetch()}>🔄 Refresh</Button>
      </div>

      {/* Stats row */}
      <div style={{ display:'grid', gridTemplateColumns:'repeat(auto-fit,minmax(140px,1fr))', gap:12, marginBottom:20 }}>
        {[
          { label:'Total Actions', value: logs.length,                                         color:'var(--primary)' },
          { label:'Uploads',       value: logs.filter(l => l.action_type==='upload_file').length, color:'var(--primary)' },
          { label:'Publishes',     value: logs.filter(l => l.action_type==='publish').length,     color:'var(--success)' },
          { label:'Deletions',     value: logs.filter(l => l.action_type?.startsWith('delete')).length, color:'var(--danger)' },
        ].map(s => (
          <div key={s.label} style={{ background:'white', borderRadius:'var(--radius-md)',
            padding:'14px 18px', boxShadow:'var(--shadow-sm)', textAlign:'center' }}>
            <div style={{ fontSize:26, fontWeight:800, color:s.color }}>{s.value}</div>
            <div style={{ fontSize:12, color:'var(--text-muted)', fontWeight:600, marginTop:4 }}>{s.label}</div>
          </div>
        ))}
      </div>

      <Card>
        {/* Search + filter */}
        <div style={{ display:'flex', gap:12, flexWrap:'wrap', alignItems:'center', marginBottom:16 }}>
          <input className="input" placeholder="Search by user or action..."
            value={search} onChange={e => handleSearch(e.target.value)}
            style={{ flex:1, minWidth:200 }}/>

          <div style={{ display:'flex', gap:6, flexWrap:'wrap' }}>
            {ACTION_TYPES.map(t => {
              const meta = ACTION_META[t];
              return (
                <button key={t} onClick={() => handleFilter(t)}
                  style={{
                    padding:'4px 12px', borderRadius:99, fontSize:12, fontWeight:600,
                    cursor:'pointer', border:'1px solid var(--border)',
                    background: filter===t ? 'var(--primary)' : 'white',
                    color:      filter===t ? 'white' : 'var(--text-body)',
                    transition: 'all .15s',
                  }}>
                  {meta ? `${meta.icon} ${meta.label}` : 'All'}
                </button>
              );
            })}
          </div>
        </div>

        {/* Results count */}
        <div style={{ fontSize:13, color:'var(--text-muted)', marginBottom:12 }}>
          {filter !== 'all' || search
            ? <>{allFiltered.length} result{allFiltered.length!==1?'s':''} found</>
            : <>{logs.length} total entries</>}
        </div>

        {/* Table */}
        <div className="table-wrap">
          <table className="table">
            <thead>
              <tr>
                <th>Time</th>
                <th>User</th>
                <th>Action</th>
                <th>Detail</th>
              </tr>
            </thead>
            <tbody>
              {isLoading && [...Array(5)].map((_,i) => (
                <tr key={i}><td colSpan={4}><div className="skeleton" style={{height:20}}/></td></tr>
              ))}
              {paged.map((log, i) => {
                const meta = ACTION_META[log.action_type] || { icon:'•', label:log.action_type, variant:'muted' };
                return (
                  <tr key={log.id || i}>
                    <td style={{ fontSize:12, color:'var(--text-muted)', whiteSpace:'nowrap' }}>
                      {fmt.date ? fmt.date(log.created_at) : log.created_at}
                    </td>
                    <td>
                      <div style={{ fontWeight:600, fontSize:13 }}>{log.username || '—'}</div>
                    </td>
                    <td>
                      <Badge variant={meta.variant}>
                        {meta.icon} {meta.label}
                      </Badge>
                    </td>
                    <td style={{ fontSize:13, color:'var(--text-body)', maxWidth:320,
                      overflow:'hidden', textOverflow:'ellipsis', whiteSpace:'nowrap' }}>
                      {log.detail || '—'}
                    </td>
                  </tr>
                );
              })}
              {!isLoading && allFiltered.length === 0 && (
                <tr><td colSpan={4}>
                  <div className="empty">
                    <div className="empty__icon">📋</div>
                    <div className="empty__title">{search || filter !== 'all' ? 'No matching entries' : 'No activity yet'}</div>
                  </div>
                </td></tr>
              )}
            </tbody>
          </table>
        </div>

        {/* Pagination */}
        <Pagination
          page={page}
          totalPages={totalPages}
          total={total}
          pageSize={PAGE_SIZE}
          onPage={p => setPage(p)}
        />
      </Card>
    </div>
  );
}// src/app/(admin)/admin/assignments/page.js
'use client';
import { useState, useCallback } from 'react';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import {
  getAssignments, createAssignment, updateAssignment,
  toggleAssignment, deleteAssignment,
  getDisplays, getFolderFiles, getFolders, uploadFiles,
} from '../../../../lib/api';
import { fmt } from '../../../../lib/utils';
import Card from '../../../../components/ui/Card';
import Badge from '../../../../components/ui/Badge';
import Button from '../../../../components/ui/Button';
import Modal from '../../../../components/ui/Modal';
import ConfirmModal from '../../../../components/ui/ConfirmModal';
import { Field, Input, Select } from '../../../../components/ui/Input';
import { useToast } from '../../../../components/ui/Toast';
import { Plus, Trash2, Edit, Upload } from 'lucide-react';
import { useDropzone } from 'react-dropzone';

// Tab: "From Library" or "Upload New"
const TABS = ['From Library', 'Upload New'];

export default function AssignmentsPage() {
  const toast = useToast();
  const qc    = useQueryClient();
  const inv   = () => qc.invalidateQueries({ queryKey:['assignments'] });

  const { data }          = useQuery({ queryKey:['assignments'], queryFn: getAssignments });
  const { data: displays } = useQuery({ queryKey:['displays'],   queryFn: getDisplays });
  const { data: folders }  = useQuery({ queryKey:['folders'],    queryFn: getFolders });
  const assignments = data?.assignments || [];

  const [createModal, setCreateModal] = useState(false);
  const [editModal,   setEditModal]   = useState(null);
  const [deleteModal, setDeleteModal] = useState(null);
  const [tab,         setTab]         = useState('From Library');

  // Library tab state
  const [selFolder,    setSelFolder]    = useState('');
  const [selectedFiles, setSelectedFiles] = useState([]); // array of file IDs
  const [form, setForm] = useState({
    display_id:'', start_date:'', end_date:'', duration_seconds: 10,
  });

  // Upload tab state
  const [uploadFolder,  setUploadFolder]  = useState('');
  const [droppedFiles,  setDroppedFiles]  = useState([]);
  const [uploading,     setUploading]     = useState(false);

  // Edit form
  const [editForm, setEditForm] = useState({ start_date:'', end_date:'', duration_seconds:10 });

  const { data: folderFiles } = useQuery({
    queryKey: ['folder-files-asg', selFolder],
    queryFn:  () => getFolderFiles(selFolder),
    enabled:  !!selFolder,
  });
  const files = folderFiles?.files || [];

  const onDrop = useCallback(accepted => setDroppedFiles(prev => [...prev, ...accepted]), []);
  const { getRootProps, getInputProps, isDragActive } = useDropzone({ onDrop });

  const createMut = useMutation({
    mutationFn: (payload) => createAssignment(payload),
    onSuccess: () => {
      inv(); setCreateModal(false);
      setForm({ display_id:'', start_date:'', end_date:'', duration_seconds:10 });
      setSelFolder(''); setSelectedFiles([]); setDroppedFiles([]);
      toast('Assignment created!');
    },
    onError: (e) => toast(e.message, 'danger'),
  });

  const editMut = useMutation({
    mutationFn: ({ id, body }) => updateAssignment(id, body),
    onSuccess: () => { inv(); setEditModal(null); toast('Updated!'); },
    onError:   (e) => toast(e.message, 'danger'),
  });

  const toggleMut = useMutation({ mutationFn: toggleAssignment, onSuccess: inv, onError: (e) => toast(e.message, 'danger') });
  const deleteMut = useMutation({
    mutationFn: deleteAssignment,
    onSuccess: () => { inv(); setDeleteModal(null); toast('Deleted'); },
    onError:   (e) => toast(e.message, 'danger'),
  });

  const toggleFile = (id) =>
    setSelectedFiles(prev => prev.includes(id) ? prev.filter(x => x !== id) : [...prev, id]);

  const handleCreate = async () => {
    if (!form.display_id) return toast('Select a display', 'warning');

    if (tab === 'From Library') {
      if (!selFolder) return toast('Select a folder', 'warning');
      if (selectedFiles.length === 0) return toast('Select at least one file', 'warning');
      // Create one assignment per selected file
      for (const fileId of selectedFiles) {
        await createMut.mutateAsync({
          media_bucket_id: Number(fileId),
          display_id:      Number(form.display_id),
          start_date:      form.start_date || new Date().toISOString().slice(0,10),
          end_date:        form.end_date   || '2099-12-31',
          duration_seconds: Number(form.duration_seconds),
        });
      }
    } else {
      // Upload new files first then assign
      if (!uploadFolder.trim()) return toast('Enter a folder name', 'warning');
      if (droppedFiles.length === 0) return toast('Select files to upload', 'warning');
      setUploading(true);
      try {
        const res = await uploadFiles(uploadFolder.trim(), droppedFiles);
        qc.invalidateQueries({ queryKey: ['folders'] });
        // Now create assignment for each uploaded file
        const uploaded = res.uploaded || [];
        for (const f of uploaded) {
          // Get the bucket ID for the uploaded file
          const freshFiles = await getFolderFiles(uploadFolder.trim());
          const match = (freshFiles.files || []).find(bf => bf.file_name === f.file_name);
          if (match) {
            await createMut.mutateAsync({
              media_bucket_id: Number(match.id),
              display_id:      Number(form.display_id),
              start_date:      form.start_date || new Date().toISOString().slice(0,10),
              end_date:        form.end_date   || '2099-12-31',
              duration_seconds: Number(form.duration_seconds),
            });
          }
        }
        setDroppedFiles([]);
        setUploadFolder('');
      } catch(e) {
        toast(e.message, 'danger');
      } finally {
        setUploading(false);
      }
    }
  };

  const active   = assignments.filter(a => a.is_active).length;
  const inactive = assignments.length - active;

  return (
    <div>
      <div className="page-header">
        <div><h2>Content Assignments</h2><p>{assignments.length} total · {active} active · {inactive} inactive</p></div>
        <Button variant="primary" onClick={() => { setCreateModal(true); setTab('From Library'); }}>
          <Plus size={16} />New Assignment
        </Button>
      </div>

      <Card>
        <div className="table-wrap">
          <table className="table">
            <thead>
              <tr><th>File</th><th>Type</th><th>Display</th><th>Period</th><th>Status</th><th>Actions</th></tr>
            </thead>
            <tbody>
              {assignments.map(a => (
                <tr key={a.id}>
                  <td>
                    <div className="table__name">{a.file_name}</div>
                    <div className="table__sub">📁 {a.folder_name}</div>
                  </td>
                  <td><Badge variant="primary">{a.file_type}</Badge></td>
                  <td>
                    <div className="table__name">{a.display_name||a.display_number}</div>
                    <Badge variant={a.display_status==='ONLINE'?'success':'danger'}>{a.display_status}</Badge>
                  </td>
                  <td style={{ fontSize:12 }}>
                    {a.end_date === '2099-12-31'
                      ? <span>From {fmt.date(a.start_date)} · <span style={{ color:'var(--success)' }}>No expiry</span></span>
                      : `${fmt.date(a.start_date)} → ${fmt.date(a.end_date)}`
                    }
                  </td>
                  <td><Badge variant={a.is_active?'success':'muted'} dot>{a.is_active?'Active':'Inactive'}</Badge></td>
                  <td>
                    <div style={{ display:'flex', gap:6 }}>
                      <Button variant="ghost" size="sm" onClick={() => {
                        setEditForm({ start_date: a.start_date?.slice(0,10)||'', end_date: a.end_date?.slice(0,10)===`2099-12-31`?'':a.end_date?.slice(0,10)||'', duration_seconds: a.duration_seconds||10 });
                        setEditModal(a);
                      }}><Edit size={13} /></Button>
                      <Button variant="ghost" size="sm" loading={toggleMut.isPending}
                        onClick={() => toggleMut.mutate(a.id)}
                        style={{ fontSize:11, fontWeight:700, color:a.is_active?'var(--warning)':'var(--success)' }}>
                        {a.is_active?'OFF':'ON'}
                      </Button>
                      <Button variant="ghost" size="sm" onClick={() => setDeleteModal(a)}>
                        <Trash2 size={13} color="var(--danger)" />
                      </Button>
                    </div>
                  </td>
                </tr>
              ))}
              {assignments.length === 0 && (
                <tr><td colSpan={6}><div className="empty"><div className="empty__icon">📅</div><div className="empty__title">No assignments yet</div></div></td></tr>
              )}
            </tbody>
          </table>
        </div>
      </Card>

      {/* Create modal — with tabs and multi-file */}
      <Modal open={createModal} onClose={() => setCreateModal(false)} title="Create Content Assignment"
        footer={<>
          <Button variant="secondary" onClick={() => setCreateModal(false)}>Cancel</Button>
          <Button variant="primary" loading={createMut.isPending || uploading} onClick={handleCreate}>
            {tab === 'From Library'
              ? `Assign ${selectedFiles.length || ''} file${selectedFiles.length !== 1 ? 's' : ''}`
              : 'Upload & Assign'}
          </Button>
        </>}>
        <div className="form-grid">
          {/* Tab switcher */}
          <div style={{ display:'flex', gap:0, borderRadius:'var(--radius-sm)', overflow:'hidden', border:'1px solid var(--border)', width:'fit-content' }}>
            {TABS.map(t => (
              <button key={t} onClick={() => setTab(t)}
                style={{ padding:'8px 16px', fontSize:13, fontWeight:600, cursor:'pointer', border:'none',
                  background: tab === t ? 'var(--primary)' : 'white',
                  color:      tab === t ? 'white' : 'var(--text-body)',
                  transition: 'all .15s' }}>
                {t}
              </button>
            ))}
          </div>

          {/* Common: display + dates + duration */}
          <Field label="Display *">
            <Select value={form.display_id} onChange={e => setForm(f => ({...f, display_id: e.target.value}))}>
              <option value="">Select display...</option>
              {(displays?.displays||[]).map(d => <option key={d.id} value={d.id}>{d.display_name} ({d.display_number})</option>)}
            </Select>
          </Field>

          <div style={{ display:'grid', gridTemplateColumns:'1fr 1fr', gap:12 }}>
            <Field label="Start Date" hint="Defaults to today if empty">
              <Input type="date" value={form.start_date} onChange={e => setForm(f => ({...f, start_date: e.target.value}))} />
            </Field>
            <Field label="End Date" hint="Leave empty for no expiry">
              <Input type="date" value={form.end_date} onChange={e => setForm(f => ({...f, end_date: e.target.value}))} />
            </Field>
          </div>

          <Field label="Duration (seconds)" hint="How long each file shows on screen">
            <Input type="number" min={1} value={form.duration_seconds} onChange={e => setForm(f => ({...f, duration_seconds: e.target.value}))} />
          </Field>

          {/* FROM LIBRARY TAB */}
          {tab === 'From Library' && (
            <>
              <Field label="Folder">
                <Select value={selFolder} onChange={e => { setSelFolder(e.target.value); setSelectedFiles([]); }}>
                  <option value="">Select folder...</option>
                  {(folders?.folders||[]).map(f => <option key={f.folder_name} value={f.folder_name}>{f.folder_name} ({f.file_count} files)</option>)}
                </Select>
              </Field>

              {selFolder && files.length > 0 && (
                <div>
                  <div style={{ display:'flex', justifyContent:'space-between', alignItems:'center', marginBottom:8 }}>
                    <label style={{ fontSize:13, fontWeight:600, color:'var(--text-body)' }}>Files — select one or more</label>
                    <button onClick={() => setSelectedFiles(selectedFiles.length === files.length ? [] : files.map(f=>f.id))}
                      style={{ fontSize:12, color:'var(--primary)', fontWeight:600, background:'none', border:'none', cursor:'pointer' }}>
                      {selectedFiles.length === files.length ? 'Deselect all' : 'Select all'}
                    </button>
                  </div>
                  <div style={{ display:'flex', flexDirection:'column', gap:6, maxHeight:180, overflowY:'auto' }}>
                    {files.map(f => {
                      const selected = selectedFiles.includes(f.id);
                      return (
                        <div key={f.id} onClick={() => toggleFile(f.id)}
                          style={{ display:'flex', alignItems:'center', gap:10, padding:'8px 12px', borderRadius:'var(--radius-sm)', cursor:'pointer',
                            border:`1.5px solid ${selected ? 'var(--primary)' : 'var(--border)'}`,
                            background: selected ? 'var(--primary-10)' : 'white', transition:'all .15s' }}>
                          <div style={{ width:18, height:18, borderRadius:4, border:`2px solid ${selected?'var(--primary)':'var(--border)'}`,
                            background: selected ? 'var(--primary)' : 'white', display:'flex', alignItems:'center', justifyContent:'center', flexShrink:0 }}>
                            {selected && <span style={{ color:'white', fontSize:11, fontWeight:800 }}>✓</span>}
                          </div>
                          <span style={{ fontSize:13, flex:1, overflow:'hidden', textOverflow:'ellipsis', whiteSpace:'nowrap' }}>{f.file_name}</span>
                          <Badge variant="primary">{f.file_type}</Badge>
                        </div>
                      );
                    })}
                  </div>
                  {selectedFiles.length > 0 && (
                    <div style={{ fontSize:12, color:'var(--primary)', fontWeight:600, marginTop:8 }}>
                      {selectedFiles.length} file{selectedFiles.length>1?'s':''} selected
                    </div>
                  )}
                </div>
              )}
            </>
          )}

          {/* UPLOAD NEW TAB */}
          {tab === 'Upload New' && (
            <>
              <Field label="Save to Folder" hint="Files will be saved here for future use">
                <Input placeholder="e.g. promo-june" value={uploadFolder} onChange={e => setUploadFolder(e.target.value)} />
              </Field>
              <div {...getRootProps()} style={{ border:`2px dashed ${isDragActive?'var(--primary)':'var(--border)'}`, borderRadius:'var(--radius-md)', padding:24, textAlign:'center', cursor:'pointer', background:isDragActive?'var(--primary-10)':'var(--bg-main)' }}>
                <input {...getInputProps()} />
                <div style={{ fontSize:28, marginBottom:8 }}>📥</div>
                <p style={{ fontSize:13, fontWeight:600, color:'var(--text-heading)' }}>{isDragActive ? 'Drop files here...' : 'Drag files or click to browse'}</p>
                <p style={{ fontSize:11, color:'var(--text-muted)', marginTop:4 }}>jpg · png · mp4 · pdf · pptx</p>
              </div>
              {droppedFiles.length > 0 && (
                <div style={{ display:'flex', flexDirection:'column', gap:6, maxHeight:140, overflowY:'auto' }}>
                  {droppedFiles.map((f,i) => (
                    <div key={i} style={{ display:'flex', alignItems:'center', gap:10, padding:'6px 12px', background:'var(--bg-main)', borderRadius:'var(--radius-sm)', fontSize:13 }}>
                      <span>📄</span>
                      <span style={{ flex:1, overflow:'hidden', textOverflow:'ellipsis', whiteSpace:'nowrap' }}>{f.name}</span>
                      <span style={{ color:'var(--text-muted)', fontSize:12 }}>{(f.size/1024/1024).toFixed(1)} MB</span>
                      <button onClick={() => setDroppedFiles(p => p.filter((_,j) => j!==i))} style={{ color:'var(--danger)', background:'none', border:'none', cursor:'pointer', fontSize:16 }}>×</button>
                    </div>
                  ))}
                </div>
              )}
            </>
          )}
        </div>
      </Modal>

      {/* Edit modal */}
      <Modal open={!!editModal} onClose={() => setEditModal(null)} title="Edit Assignment" size="sm"
        footer={<>
          <Button variant="secondary" onClick={() => setEditModal(null)}>Cancel</Button>
          <Button variant="primary" loading={editMut.isPending}
            onClick={() => editMut.mutate({ id: editModal.id, body: {
              ...editForm,
              end_date: editForm.end_date || '2099-12-31',
            }})}>Save</Button>
        </>}>
        <div className="form-grid">
          <div style={{ display:'grid', gridTemplateColumns:'1fr 1fr', gap:12 }}>
            <Field label="Start Date"><Input type="date" value={editForm.start_date} onChange={e=>setEditForm(f=>({...f,start_date:e.target.value}))} /></Field>
            <Field label="End Date" hint="Empty = no expiry"><Input type="date" value={editForm.end_date} onChange={e=>setEditForm(f=>({...f,end_date:e.target.value}))} /></Field>
          </div>
          <Field label="Duration (seconds)">
            <Input type="number" min={1} value={editForm.duration_seconds} onChange={e=>setEditForm(f=>({...f,duration_seconds:e.target.value}))} />
          </Field>
        </div>
      </Modal>

      <ConfirmModal open={!!deleteModal} onClose={() => setDeleteModal(null)}
        title="Delete Assignment"
        message={`Remove assignment for "${deleteModal?.file_name}"?`}
        loading={deleteMut.isPending} onConfirm={() => deleteMut.mutate(deleteModal.id)} />
    </div>
  );
}
// loading.js — skeleton shown while page data loads
export default function Loading() {
  return (
    <div>
      <div style={{display:'flex',justifyContent:'space-between',alignItems:'center',marginBottom:24}}>
        <div><div className="skeleton" style={{width:200,height:28,marginBottom:8}} /><div className="skeleton" style={{width:140,height:16}} /></div>
        <div className="skeleton" style={{width:120,height:40}} />
      </div>
      <div style={{display:'grid',gridTemplateColumns:'repeat(auto-fit,minmax(200px,1fr))',gap:16,marginBottom:24}}>
        {[...Array(4)].map((_,i)=><div key={i} className="skeleton" style={{height:100,borderRadius:20}} />)}
      </div>
      <div className="skeleton" style={{height:300,borderRadius:20}} />
    </div>
  );
}
'use client';
// src/app/(admin)/admin/content/page.js
import React from 'react';
import { useState, useCallback } from 'react';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import {
  getContent, getContentFiles, setDuration, deleteContentFile,
  getLines, getFolders, getFolderFiles, publishContent, unpublishContent,
  getPublishStatus, uploadFiles, getContentByLine,
} from '../../../../lib/api';
import { fmt } from '../../../../lib/utils';
import Card from '../../../../components/ui/Card';
import Badge from '../../../../components/ui/Badge';
import Button from '../../../../components/ui/Button';
import Modal from '../../../../components/ui/Modal';
import ProgressBar from '../../../../components/ui/ProgressBar';
import ConfirmModal from '../../../../components/ui/ConfirmModal';
import { Field, Input, Select } from '../../../../components/ui/Input';
import { useToast } from '../../../../components/ui/Toast';
import { Send, StopCircle, ChevronDown, ChevronUp, Trash2, Clock, Monitor, LayoutGrid, List } from 'lucide-react';
import { useDropzone } from 'react-dropzone';

const BASE_URL  = process.env.NEXT_PUBLIC_API_URL || 'http://localhost:5004';
const TABS      = ['From Library', 'Upload New'];
const FILE_ICON = { video:'🎬', image:'🖼️', pdf:'📄', presentation:'📊' };

// Proxy URL for image thumbnails
const thumbUrl = (filePath) => {
  if (!filePath) return null;
  const parts    = filePath.split('/');
  const cleanPath = parts[0] === 'upload' ? parts.slice(1).join('/') : parts.join('/');
  return `/api/logo?path=/uploads/${cleanPath}`;
};

// ── Per-TV card (matches Image 3 from screenshots) ────────────────────
function TvContentCard({ tv }) {
  const [imgErrors, setImgErrors] = useState({});
  const statusColor = tv.status === 'ONLINE' ? 'var(--success)' : 'var(--danger)';

  return (
    <div style={{
      background:'white', borderRadius:'var(--radius-lg)', overflow:'hidden',
      boxShadow:'var(--shadow-sm)', border:'1px solid var(--border)',
      display:'flex', flexDirection:'column',
    }}>
      {/* TV header */}
      <div style={{ padding:'14px 16px', borderBottom:'1px solid var(--border)', display:'flex', alignItems:'center', gap:10 }}>
        <div style={{ width:8, height:8, borderRadius:'50%', background: statusColor, flexShrink:0 }} />
        <div style={{ flex:1, minWidth:0 }}>
          <div style={{ fontWeight:700, fontSize:14, color:'var(--text-heading)', overflow:'hidden', textOverflow:'ellipsis', whiteSpace:'nowrap' }}>
            {tv.display_name}
          </div>
          <code style={{ fontSize:11, color:'var(--text-muted)' }}>{tv.display_number}</code>
        </div>
        <Badge variant={tv.status==='ONLINE'?'success':'danger'}>{tv.status}</Badge>
      </div>

      {/* File list */}
      <div style={{ flex:1, padding:'12px 14px', display:'flex', flexDirection:'column', gap:8 }}>
        {tv.files.length === 0 ? (
          <div style={{ textAlign:'center', padding:'20px 0', color:'var(--text-muted)', fontSize:13 }}>
            No content published
          </div>
        ) : (
          tv.files.map((f, idx) => (
            <div key={f.id} style={{
              display:'flex', alignItems:'center', gap:10,
              padding:'8px 10px', background:'var(--bg-main)',
              borderRadius:'var(--radius-sm)', border:'1px solid var(--border)',
            }}>
              {/* Sequence number */}
              <div style={{ width:22, height:22, borderRadius:'50%', background:'var(--primary)', color:'white', display:'flex', alignItems:'center', justifyContent:'center', fontSize:11, fontWeight:700, flexShrink:0 }}>
                {idx + 1}
              </div>

              {/* Thumbnail for images */}
              {f.file_type === 'image' && thumbUrl(f.file_path) && !imgErrors[f.id] ? (
                <div style={{ width:40, height:40, borderRadius:6, overflow:'hidden', flexShrink:0, border:'1px solid var(--border)' }}>
                  <img
                    src={thumbUrl(f.file_path)}
                    alt={f.file_name}
                    style={{ width:'100%', height:'100%', objectFit:'cover' }}
                    onError={() => setImgErrors(p => ({ ...p, [f.id]: true }))}
                  />
                </div>
              ) : (
                <div style={{ width:40, height:40, borderRadius:6, background:'var(--bg-main)', display:'flex', alignItems:'center', justifyContent:'center', fontSize:20, flexShrink:0, border:'1px solid var(--border)' }}>
                  {FILE_ICON[f.file_type] || '📄'}
                </div>
              )}

              {/* File info */}
              <div style={{ flex:1, minWidth:0 }}>
                <div style={{ fontSize:12, fontWeight:600, color:'var(--text-heading)', overflow:'hidden', textOverflow:'ellipsis', whiteSpace:'nowrap' }}>
                  {f.file_name}
                </div>
                <div style={{ fontSize:11, color:'var(--text-muted)', marginTop:1 }}>
                  {f.file_type} {f.duration ? `· ${f.duration}s` : ''}
                </div>
              </div>
            </div>
          ))
        )}
      </div>

      {/* Footer */}
      <div style={{ padding:'10px 14px', borderTop:'1px solid var(--border)', fontSize:12, color:'var(--text-muted)', display:'flex', justifyContent:'space-between' }}>
        <span>{tv.files.length} file{tv.files.length !== 1 ? 's' : ''}</span>
        {tv.last_heartbeat && <span>{fmt.ago(tv.last_heartbeat)}</span>}
      </div>
    </div>
  );
}

export default function ContentPage() {
  const toast = useToast();
  const qc    = useQueryClient();

  const { data: contentData } = useQuery({ queryKey:['content'],  queryFn: getContent });
  const { data: linesData   } = useQuery({ queryKey:['lines'],    queryFn: getLines });
  const { data: foldersData } = useQuery({ queryKey:['folders'],  queryFn: getFolders });

  const content = contentData?.content || [];
  const lines   = linesData?.lines     || [];
  const folders = foldersData?.folders || [];

  // View mode: 'cards' = per-TV grid, 'table' = list
  const [viewMode,     setViewMode]     = useState('cards');
  const [selectedLine, setSelectedLine] = useState('');

  // Publish modal state
  const [publishModal, setPublishModal] = useState(false);
  const [publishTab,   setPublishTab]   = useState('From Library');
  const [pForm, setPForm] = useState({ production_line_id:'', folder_name:'', duration:10 });
  const [selectedFiles, setSelectedFiles] = useState([]);
  const [uploadFiles2,  setUploadFiles2]  = useState([]);
  const [uploadFolder,  setUploadFolder]  = useState('');
  const [uploadingNew,  setUploadingNew]  = useState(false);

  // Table expand state
  const [expandedId,  setExpandedId]  = useState(null);
  const [editDurId,   setEditDurId]   = useState(null);
  const [newDur,      setNewDur]      = useState('');
  const [deleteFile,  setDeleteFile]  = useState(null);
  const [statusLineId, setStatusLineId] = useState(null);

  // Load content by line for card view
  const { data: cardData, isLoading: cardLoading } = useQuery({
    queryKey: ['content-by-line', selectedLine],
    queryFn:  () => getContentByLine(selectedLine),
    enabled:  !!selectedLine && viewMode === 'cards',
  });
  const tvCards = cardData?.tvs || [];

  // Folder files for publish modal
  const { data: folderFilesData } = useQuery({
    queryKey: ['publish-folder-files', pForm.folder_name],
    queryFn:  () => getFolderFiles(pForm.folder_name),
    enabled:  !!pForm.folder_name && publishTab === 'From Library',
  });
  const folderFileList = folderFilesData?.files || [];

  // Expanded row files
  const { data: filesData } = useQuery({
    queryKey: ['content-files', expandedId],
    queryFn:  () => getContentFiles(expandedId),
    enabled:  !!expandedId,
  });
  const expandedFiles = filesData?.files || [];

  // Download status
  const { data: statusData } = useQuery({
    queryKey: ['publish-status', statusLineId],
    queryFn:  () => getPublishStatus(statusLineId),
    enabled:  !!statusLineId,
    refetchInterval: 3000,
  });

  const onDrop = useCallback(accepted => setUploadFiles2(p => [...p, ...accepted]), []);
  const { getRootProps, getInputProps, isDragActive } = useDropzone({ onDrop });

  const publishMut = useMutation({
    mutationFn: publishContent,
    onSuccess: (d) => {
      qc.invalidateQueries({ queryKey:['content'] });
      qc.invalidateQueries({ queryKey:['content-by-line', pForm.production_line_id] });
      setPublishModal(false);
      setStatusLineId(Number(pForm.production_line_id));
      setSelectedFiles([]); setUploadFiles2([]);
      toast(`Published to ${d.tv_count} TVs!`);
    },
    onError: (e) => toast(e.message, 'danger'),
  });

  const unpublishMut = useMutation({
    mutationFn: unpublishContent,
    onSuccess: () => {
      qc.invalidateQueries({ queryKey:['content'] });
      qc.invalidateQueries({ queryKey:['content-by-line', selectedLine] });
      toast('Unpublished');
    },
    onError: (e) => toast(e.message, 'danger'),
  });

  const durMut = useMutation({
    mutationFn: ({ id, dur }) => setDuration(id, { duration: dur }),
    onSuccess: () => { qc.invalidateQueries({ queryKey:['content'] }); setEditDurId(null); toast('Duration updated'); },
    onError:   (e) => toast(e.message, 'danger'),
  });

  const delFileMut = useMutation({
    mutationFn: (fid) => deleteContentFile(fid),
    onSuccess: () => {
      qc.invalidateQueries({ queryKey:['content'] });
      qc.invalidateQueries({ queryKey:['content-files', expandedId] });
      setDeleteFile(null); toast('File removed');
    },
    onError: (e) => toast(e.message, 'danger'),
  });

  const handlePublish = async () => {
    if (!pForm.production_line_id) return toast('Select a production line', 'warning');
    if (publishTab === 'From Library') {
      if (!pForm.folder_name) return toast('Select a folder', 'warning');
      publishMut.mutate({
        production_line_id: Number(pForm.production_line_id),
        folder_name:        pForm.folder_name,
        duration:           Number(pForm.duration),
        file_ids:           selectedFiles.length > 0 ? selectedFiles : undefined,
      });
    } else {
      if (!uploadFolder.trim()) return toast('Enter a folder name', 'warning');
      if (uploadFiles2.length === 0) return toast('Select files', 'warning');
      setUploadingNew(true);
      try {
        await uploadFiles(uploadFolder.trim(), uploadFiles2);
        qc.invalidateQueries({ queryKey: ['folders'] });
        publishMut.mutate({ production_line_id: Number(pForm.production_line_id), folder_name: uploadFolder.trim(), duration: Number(pForm.duration) });
      } catch(e) { toast(e.message, 'danger'); }
      finally { setUploadingNew(false); }
    }
  };

  const toggleFile = (id) => setSelectedFiles(p => p.includes(id) ? p.filter(x=>x!==id) : [...p,id]);
  const STATUS_ICON = { completed:'✅', downloading:'⬇️', pending:'⏳' };

  return (
    <div>
      <div className="page-header">
        <div><h2>Content &amp; Publish</h2><p>Manage media content pushed to displays</p></div>
        <Button variant="primary" onClick={() => { setPublishModal(true); setPublishTab('From Library'); setSelectedFiles([]); setUploadFiles2([]); }}>
          <Send size={16}/> Publish Content
        </Button>
      </div>

      {/* Download progress */}
      {statusData && (
        <Card style={{ marginBottom:20, border:'2px solid var(--primary)' }}>
          <div style={{ display:'flex', alignItems:'center', justifyContent:'space-between', marginBottom:12 }}>
            <div style={{ fontWeight:700, fontSize:15 }}>📡 Download Progress</div>
            <Button variant="ghost" size="sm" onClick={() => setStatusLineId(null)}>✕ Close</Button>
          </div>
          <div style={{ marginBottom:12 }}>
            <div style={{ display:'flex', justifyContent:'space-between', fontSize:13, marginBottom:6 }}>
              <span>{statusData.completed} / {statusData.total} TVs completed</span>
              <span style={{ fontWeight:700, color:'var(--primary)' }}>{Math.round((statusData.completed/Math.max(statusData.total,1))*100)}%</span>
            </div>
            <ProgressBar value={statusData.completed} max={statusData.total||1} size="md"/>
          </div>
          <div style={{ display:'grid', gridTemplateColumns:'repeat(auto-fill,minmax(180px,1fr))', gap:8 }}>
            {(statusData.tvs||[]).map(tv => (
              <div key={tv.display_id} style={{ padding:'8px 12px', background:'var(--bg-main)', borderRadius:'var(--radius-sm)', fontSize:13, display:'flex', justifyContent:'space-between', alignItems:'center' }}>
                <span style={{ fontWeight:600 }}>{tv.display_number}</span>
                <span>{STATUS_ICON[tv.status]} {tv.status}</span>
              </div>
            ))}
          </div>
        </Card>
      )}

      {/* View controls */}
      <div style={{ display:'flex', alignItems:'center', gap:12, marginBottom:20, flexWrap:'wrap' }}>
        {/* View toggle */}
        <div style={{ display:'flex', borderRadius:'var(--radius-sm)', overflow:'hidden', border:'1px solid var(--border)' }}>
          <button onClick={() => setViewMode('cards')}
            style={{ padding:'8px 14px', cursor:'pointer', border:'none', display:'flex', alignItems:'center', gap:6, fontSize:13, fontWeight:600,
              background: viewMode==='cards'?'var(--primary)':'white',
              color:      viewMode==='cards'?'white':'var(--text-body)' }}>
            <LayoutGrid size={14}/> TV Cards
          </button>
          <button onClick={() => setViewMode('table')}
            style={{ padding:'8px 14px', cursor:'pointer', border:'none', display:'flex', alignItems:'center', gap:6, fontSize:13, fontWeight:600,
              background: viewMode==='table'?'var(--primary)':'white',
              color:      viewMode==='table'?'white':'var(--text-body)' }}>
            <List size={14}/> Table
          </button>
        </div>

        {/* Line selector for card view */}
        {viewMode === 'cards' && (
          <Select value={selectedLine} onChange={e => setSelectedLine(e.target.value)} style={{ width:260 }}>
            <option value="">Select production line to view TVs...</option>
            {lines.map(l => <option key={l.id} value={l.id}>{l.production_line_name}</option>)}
          </Select>
        )}
      </div>

      {/* ── CARD VIEW — per-TV grid ── */}
      {viewMode === 'cards' && (
        <div>
          {!selectedLine ? (
            <Card>
              <div className="empty">
                <div style={{ fontSize:48, marginBottom:12 }}>📺</div>
                <div className="empty__title">Select a production line above</div>
                <p>Choose a line to see all its TVs and their published content</p>
              </div>
            </Card>
          ) : cardLoading ? (
            <div style={{ display:'grid', gridTemplateColumns:'repeat(auto-fill,minmax(260px,1fr))', gap:16 }}>
              {[...Array(4)].map((_,i) => <div key={i} className="skeleton" style={{ height:280, borderRadius:'var(--radius-lg)' }}/>)}
            </div>
          ) : tvCards.length === 0 ? (
            <Card>
              <div className="empty">
                <div style={{ fontSize:48, marginBottom:12 }}>📺</div>
                <div className="empty__title">No displays in this line</div>
                <p>Assign displays to this production line first</p>
              </div>
            </Card>
          ) : (
            <>
              <div style={{ display:'flex', alignItems:'center', justifyContent:'space-between', marginBottom:16 }}>
                <div style={{ fontSize:14, color:'var(--text-muted)' }}>
                  {tvCards.length} TV{tvCards.length!==1?'s':''} ·{' '}
                  <span style={{ color:'var(--success)', fontWeight:600 }}>{tvCards.filter(t=>t.status==='ONLINE').length} online</span>
                  {' · '}
                  <span style={{ fontWeight:600 }}>{tvCards.reduce((s,t)=>s+t.files.length,0)} total files</span>
                </div>
                <Button variant="secondary" size="sm" onClick={() => qc.invalidateQueries({ queryKey:['content-by-line', selectedLine] })}>
                  🔄 Refresh
                </Button>
              </div>
              <div style={{ display:'grid', gridTemplateColumns:'repeat(auto-fill,minmax(260px,1fr))', gap:16 }}>
                {tvCards.map(tv => <TvContentCard key={tv.id} tv={tv}/>)}
              </div>
            </>
          )}
        </div>
      )}

      {/* ── TABLE VIEW ── */}
      {viewMode === 'table' && (
        <Card title="Published Content Records">
          <div className="table-wrap">
            <table className="table">
              <thead>
                <tr><th>Display</th><th>Line</th><th>Files</th><th>Duration</th><th>Status</th><th>Updated</th><th>Actions</th></tr>
              </thead>
              <tbody>
                {content.map(c => (
                  <React.Fragment key={c.id}>
                    <tr>
                      <td>
                        <div className="table__name">{c.display_name||c.display_number}</div>
                        <div className="table__sub"><code style={{fontSize:11}}>{c.display_number}</code></div>
                      </td>
                      <td style={{fontSize:13}}>{c.production_line_name}</td>
                      <td><Badge variant="primary">{c.file_count} files</Badge></td>
                      <td>
                        {editDurId === c.id ? (
                          <div style={{display:'flex',gap:6,alignItems:'center'}}>
                            <Input type="number" value={newDur} onChange={e=>setNewDur(e.target.value)} style={{width:70,height:32,fontSize:13}}/>
                            <Button variant="primary" size="sm" loading={durMut.isPending} onClick={()=>durMut.mutate({id:c.id,dur:Number(newDur)})}>✓</Button>
                            <Button variant="ghost" size="sm" onClick={()=>setEditDurId(null)}>✕</Button>
                          </div>
                        ) : (
                          <div style={{display:'flex',alignItems:'center',gap:8}}>
                            <span style={{fontSize:13}}>{c.duration}s</span>
                            <button onClick={()=>{setEditDurId(c.id);setNewDur(c.duration);}}
                              style={{padding:'2px 6px',border:'1px solid var(--border)',borderRadius:6,cursor:'pointer',background:'white',fontSize:11}}>
                              <Clock size={11}/>
                            </button>
                          </div>
                        )}
                      </td>
                      <td><Badge variant={c.is_published?'success':'muted'}>{c.is_published?'Published':'Draft'}</Badge></td>
                      <td style={{fontSize:12,color:'var(--text-muted)'}}>{fmt.ago(c.updated_at)}</td>
                      <td>
                        <div style={{display:'flex',gap:6}}>
                          {c.is_published && (
                            <Button variant="danger" size="sm" loading={unpublishMut.isPending}
                              onClick={() => unpublishMut.mutate({ production_line_id: Number(c.production_line_id) })}>
                              <StopCircle size={13}/>
                            </Button>
                          )}
                          <Button variant="ghost" size="sm" onClick={() => setExpandedId(expandedId===c.id?null:c.id)}>
                            {expandedId===c.id?<ChevronUp size={14}/>:<ChevronDown size={14}/>}
                          </Button>
                        </div>
                      </td>
                    </tr>
                    {expandedId === c.id && (
                      <tr>
                        <td colSpan={7} style={{ padding:'0 16px 16px', background:'var(--bg-main)' }}>
                          <div style={{ borderRadius:'var(--radius-md)', overflow:'hidden', border:'1px solid var(--border)' }}>
                            <table className="table" style={{ margin:0 }}>
                              <thead><tr><th>#</th><th>Filename</th><th>Updated</th><th></th></tr></thead>
                              <tbody>
                                {expandedFiles.map((f,i) => (
                                  <tr key={f.id}>
                                    <td style={{color:'var(--text-muted)',fontSize:12}}>{f.sequence_order||i+1}</td>
                                    <td>
                                      <div style={{display:'flex',alignItems:'center',gap:8}}>
                                        <span>{FILE_ICON[f.file_type]||'📄'}</span>
                                        <div className="table__name" style={{fontSize:13}}>{f.file_name}</div>
                                      </div>
                                    </td>
                                    <td style={{fontSize:11}}>{fmt.ago(f.updated_at)}</td>
                                    <td>
                                      <Button variant="ghost" size="sm" onClick={() => setDeleteFile(f)}>
                                        <Trash2 size={13} color="var(--danger)"/>
                                      </Button>
                                    </td>
                                  </tr>
                                ))}
                                {expandedFiles.length === 0 && (
                                  <tr key="no-files"><td colSpan={4}><div className="empty" style={{padding:'16px'}}><div className="empty__title">No files</div></div></td></tr>
                                )}
                              </tbody>
                            </table>
                          </div>
                        </td>
                      </tr>
                    )}
                  </React.Fragment>
                ))}
                {content.length === 0 && (
                  <tr key="empty"><td colSpan={7}><div className="empty"><div className="empty__icon">📺</div><div className="empty__title">No content yet</div></div></td></tr>
                )}
              </tbody>
            </table>
          </div>
        </Card>
      )}

      {/* ── Publish Modal ── */}
      <Modal open={publishModal} onClose={() => setPublishModal(false)} title="Publish Content to TVs"
        footer={<>
          <Button variant="secondary" onClick={() => setPublishModal(false)}>Cancel</Button>
          <Button variant="primary" loading={publishMut.isPending || uploadingNew} onClick={handlePublish}>
            <Send size={14}/> {publishTab==='From Library' ? `Publish ${selectedFiles.length>0?`${selectedFiles.length} files`:'all files'}` : 'Upload & Publish'}
          </Button>
        </>}>
        <div className="form-grid">
          {/* Tabs */}
          <div style={{ display:'flex', borderRadius:'var(--radius-sm)', overflow:'hidden', border:'1px solid var(--border)', width:'fit-content' }}>
            {TABS.map(t => (
              <button key={t} onClick={() => { setPublishTab(t); setSelectedFiles([]); setUploadFiles2([]); }}
                style={{ padding:'8px 18px', fontSize:13, fontWeight:600, cursor:'pointer', border:'none',
                  background: publishTab===t?'var(--primary)':'white', color: publishTab===t?'white':'var(--text-body)', transition:'all .15s' }}>
                {t}
              </button>
            ))}
          </div>

          <Field label="Production Line *">
            <Select value={pForm.production_line_id} onChange={e => setPForm(f=>({...f,production_line_id:e.target.value}))}>
              <option value="">Select a line...</option>
              {lines.map(l => <option key={l.id} value={l.id}>{l.production_line_name}</option>)}
            </Select>
          </Field>
          <Field label="Slide Duration (seconds)">
            <Input type="number" min={1} value={pForm.duration} onChange={e => setPForm(f=>({...f,duration:e.target.value}))}/>
          </Field>

          {publishTab === 'From Library' && (
            <>
              <Field label="Media Folder *">
                <Select value={pForm.folder_name} onChange={e => { setPForm(f=>({...f,folder_name:e.target.value})); setSelectedFiles([]); }}>
                  <option value="">Select folder...</option>
                  {folders.map(f => <option key={f.folder_name} value={f.folder_name}>{f.folder_name} ({f.file_count} files)</option>)}
                </Select>
              </Field>
              {pForm.folder_name && folderFileList.length > 0 && (
                <div>
                  <div style={{ display:'flex', justifyContent:'space-between', alignItems:'center', marginBottom:8 }}>
                    <label style={{ fontSize:13, fontWeight:600 }}>Files</label>
                    <button onClick={() => setSelectedFiles(selectedFiles.length===folderFileList.length?[]:folderFileList.map(f=>f.id))}
                      style={{ fontSize:12, color:'var(--primary)', fontWeight:600, background:'none', border:'none', cursor:'pointer' }}>
                      {selectedFiles.length===folderFileList.length?'Deselect all':'Select all'}
                    </button>
                  </div>
                  <div style={{ display:'flex', flexDirection:'column', gap:6, maxHeight:200, overflowY:'auto' }}>
                    {folderFileList.map(f => {
                      const sel = selectedFiles.includes(f.id);
                      return (
                        <div key={f.id} onClick={() => toggleFile(f.id)}
                          style={{ display:'flex', alignItems:'center', gap:10, padding:'8px 12px', borderRadius:'var(--radius-sm)', cursor:'pointer',
                            border:`1.5px solid ${sel?'var(--primary)':'var(--border)'}`, background:sel?'var(--primary-10)':'white', transition:'all .15s' }}>
                          <div style={{ width:18, height:18, borderRadius:4, border:`2px solid ${sel?'var(--primary)':'var(--border)'}`, background:sel?'var(--primary)':'white', display:'flex', alignItems:'center', justifyContent:'center', flexShrink:0 }}>
                            {sel && <span style={{ color:'white', fontSize:11, fontWeight:800 }}>✓</span>}
                          </div>
                          <span style={{ fontSize:16 }}>{FILE_ICON[f.file_type]||'📄'}</span>
                          <span style={{ fontSize:13, flex:1, overflow:'hidden', textOverflow:'ellipsis', whiteSpace:'nowrap' }}>{f.file_name}</span>
                          <Badge variant="primary">{f.file_type}</Badge>
                        </div>
                      );
                    })}
                  </div>
                  {selectedFiles.length===0 && <div style={{ fontSize:12, color:'var(--text-muted)', marginTop:6 }}>No selection = all {folderFileList.length} files published</div>}
                </div>
              )}
              <div style={{ background:'var(--warning-10)', padding:'10px 14px', borderRadius:'var(--radius-sm)', fontSize:13, color:'var(--warning)' }}>
                ⚡ Files matched to TVs by display number in filename
              </div>
            </>
          )}

          {publishTab === 'Upload New' && (
            <>
              <Field label="Save to Folder">
                <Input placeholder="e.g. promo-june" value={uploadFolder} onChange={e => setUploadFolder(e.target.value)}/>
              </Field>
              <div {...getRootProps()} style={{ border:`2px dashed ${isDragActive?'var(--primary)':'var(--border)'}`, borderRadius:'var(--radius-md)', padding:24, textAlign:'center', cursor:'pointer', background:isDragActive?'var(--primary-10)':'var(--bg-main)' }}>
                <input {...getInputProps()}/>
                <div style={{ fontSize:28, marginBottom:8 }}>📥</div>
                <p style={{ fontSize:13, fontWeight:600 }}>{isDragActive?'Drop files...':'Drag files or click to browse'}</p>
              </div>
              {uploadFiles2.length > 0 && (
                <div style={{ display:'flex', flexDirection:'column', gap:6 }}>
                  {uploadFiles2.map((f,i) => (
                    <div key={i} style={{ display:'flex', alignItems:'center', gap:10, padding:'6px 12px', background:'var(--bg-main)', borderRadius:'var(--radius-sm)', fontSize:13 }}>
                      <span>📄</span>
                      <span style={{ flex:1, overflow:'hidden', textOverflow:'ellipsis', whiteSpace:'nowrap' }}>{f.name}</span>
                      <button onClick={() => setUploadFiles2(p=>p.filter((_,j)=>j!==i))} style={{ color:'var(--danger)', background:'none', border:'none', cursor:'pointer', fontSize:16 }}>×</button>
                    </div>
                  ))}
                </div>
              )}
            </>
          )}
        </div>
      </Modal>

      <ConfirmModal open={!!deleteFile} onClose={() => setDeleteFile(null)}
        title="Remove File" message={`Remove "${deleteFile?.file_name}"?`}
        loading={delFileMut.isPending} onConfirm={() => delFileMut.mutate(deleteFile.id)}/>
    </div>
  );
}
// loading.js — skeleton shown while page data loads
export default function Loading() {
  return (
    <div>
      <div style={{display:'flex',justifyContent:'space-between',alignItems:'center',marginBottom:24}}>
        <div><div className="skeleton" style={{width:200,height:28,marginBottom:8}} /><div className="skeleton" style={{width:140,height:16}} /></div>
        <div className="skeleton" style={{width:120,height:40}} />
      </div>
      <div style={{display:'grid',gridTemplateColumns:'repeat(auto-fit,minmax(200px,1fr))',gap:16,marginBottom:24}}>
        {[...Array(4)].map((_,i)=><div key={i} className="skeleton" style={{height:100,borderRadius:20}} />)}
      </div>
      <div className="skeleton" style={{height:300,borderRadius:20}} />
    </div>
  );
}
// src/app/(admin)/admin/dashboard/page.js
'use client';
import { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { getDashboardClient, getActivityLog } from '../../../../lib/api';
import StatCard from '../../../../components/ui/StatCard';
import Card from '../../../../components/ui/Card';
import Badge from '../../../../components/ui/Badge';
import Button from '../../../../components/ui/Button';
import { fmt } from '../../../../lib/utils';
import { Monitor, Users, GitBranch, FolderOpen, CheckCircle, Clock } from 'lucide-react';
import Link from 'next/link';

const ACTION_ICON = {
  upload_file:    { icon:'📤', color:'var(--primary)' },
  delete_file:    { icon:'🗑️',  color:'var(--danger)' },
  publish:        { icon:'📡', color:'var(--success)' },
  unpublish:      { icon:'🔕', color:'var(--warning)' },
  create_user:    { icon:'👤', color:'var(--primary)' },
  delete_user:    { icon:'❌', color:'var(--danger)' },
  create_display: { icon:'📺', color:'var(--primary)' },
  delete_display: { icon:'🗑️',  color:'var(--danger)' },
};

export default function AdminDashboard() {
  const { data }         = useQuery({ queryKey: ['client-dashboard'], queryFn: getDashboardClient, refetchInterval: 30_000 });
  const { data: logData } = useQuery({ queryKey: ['activity-log'], queryFn: () => getActivityLog(50), refetchInterval: 30_000 });

  const d = data?.displays || {};
  const u = data?.users    || {};
  const l = data?.lines    || {};
  const m = data?.media    || {};
  const p = data?.published || {};
  const displaysWithContent = data?.displays_with_content || [];
  const logs = logData?.logs || [];

  return (
    <div>
      <div className="page-header">
        <div><h2>Dashboard</h2><p>Your digital signage at a glance</p></div>
      </div>

      <div className="stats-grid" style={{ gridTemplateColumns:'repeat(auto-fit,minmax(170px,1fr))', marginBottom:24 }}>
        <StatCard icon={Monitor}     label="Total Displays"    value={d.total||0}           color="primary" />
        <StatCard icon={Monitor}     label="Online Now"        value={d.online||0}          color="success" />
        <StatCard icon={Users}       label="Total Users"       value={u.total||0}           color="secondary" />
        <StatCard icon={GitBranch}   label="Active Lines"      value={l.active||0}          color="warning" />
        <StatCard icon={FolderOpen}  label="Media Files"       value={m.total_files||0}     color="primary" />
        <StatCard icon={CheckCircle} label="Published Content" value={p.total_published||0} color="success" />
      </div>

      <div className="two-col" style={{ marginBottom:24 }}>
        {/* Displays with content */}
        <Card title="Displays" subtitle="Live status of all screens"
          action={<Link href="/admin/displays"><Button variant="ghost" size="sm">View all</Button></Link>}>
          <div style={{ display:'flex', flexDirection:'column', gap:10 }}>
            {displaysWithContent.slice(0,5).map(disp => (
              <div key={disp.id} style={{ display:'flex', alignItems:'center', gap:12, padding:'10px 14px', background:'var(--bg-main)', borderRadius:'var(--radius-sm)' }}>
                <div style={{ width:10, height:10, borderRadius:'50%', background: disp.status==='ONLINE'?'var(--success)':'var(--danger)', flexShrink:0 }} />
                <div style={{ flex:1 }}>
                  <div style={{ fontWeight:600, fontSize:13, color:'var(--text-heading)' }}>{disp.display_name}</div>
                  <div style={{ fontSize:11, color:'var(--text-muted)' }}>
                    {disp.content_count} files
                    {disp.temperature && <span style={{ marginLeft:8, color:'var(--warning)' }}>🌡 {disp.temperature}</span>}
                  </div>
                </div>
                <Badge variant={disp.status==='ONLINE'?'success':'danger'}>{disp.status}</Badge>
              </div>
            ))}
            {displaysWithContent.length === 0 && (
              <div className="empty"><div className="empty__title">No displays yet</div></div>
            )}
          </div>
        </Card>

        {/* Activity log — Feature 8 */}
        <Card title="Activity Log" subtitle="Recent actions by all users"
          action={<Link href="/admin/activity"><Button variant="ghost" size="sm">View all</Button></Link>}>
          <div style={{ display:'flex', flexDirection:'column', gap:8, maxHeight:300, overflowY:'auto' }}>
            {logs.slice(0,15).map(log => {
              const meta = ACTION_ICON[log.action_type] || { icon:'ℹ️', color:'var(--text-muted)' };
              return (
                <div key={log.id} style={{ display:'flex', alignItems:'flex-start', gap:10, padding:'8px 0', borderBottom:'1px solid var(--border)' }}>
                  <div style={{ fontSize:18, flexShrink:0, lineHeight:1, marginTop:2 }}>{meta.icon}</div>
                  <div style={{ flex:1, minWidth:0 }}>
                    <div style={{ fontSize:13, color:'var(--text-heading)', overflow:'hidden', textOverflow:'ellipsis', whiteSpace:'nowrap' }}>
                      <span style={{ fontWeight:700, color: meta.color }}>{log.username}</span>
                      {' · '}
                      <span>{log.detail || log.action_type}</span>
                    </div>
                    <div style={{ fontSize:11, color:'var(--text-muted)', marginTop:2 }}>{fmt.ago(log.created_at)}</div>
                  </div>
                </div>
              );
            })}
            {logs.length === 0 && <div className="empty"><div className="empty__title">No activity yet</div></div>}
          </div>
        </Card>
      </div>
    </div>
  );
}
// src/app/(admin)/admin/displays/[id]/page.js
'use client';
import { useState }         from 'react';
import { useParams }        from 'next/navigation';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { getDisplay, setVolume, resetDisplayPassword, getAssignmentsByDisplay, getLineByDisplay } from '../../../../../lib/api';
import { fmt }              from '../../../../../lib/utils';
import Card                 from '../../../../../components/ui/Card';
import Badge                from '../../../../../components/ui/Badge';
import Button               from '../../../../../components/ui/Button';
import Modal                from '../../../../../components/ui/Modal';
import { Field, Input }     from '../../../../../components/ui/Input';
import { useToast }         from '../../../../../components/ui/Toast';
import { ArrowLeft, Volume2, Key, Thermometer, RefreshCw, GitBranch, User, Monitor } from 'lucide-react';
import Link                 from 'next/link';

const FILE_TYPE_ICON = { video:'🎬', image:'🖼️', pdf:'📄', presentation:'📊' };

export default function DisplayDetailPage() {
  const { id }  = useParams();
  const toast   = useToast();
  const qc      = useQueryClient();
  const [pwModal, setPwModal] = useState(false);
  const [newPw,   setNewPw]   = useState('');

  const { data, refetch } = useQuery({
    queryKey: ['display', id],
    queryFn:  () => getDisplay(id),
    refetchInterval: 10_000,
  });
  const { data: asgData } = useQuery({
    queryKey: ['assignments-display', id],
    queryFn:  () => getAssignmentsByDisplay(id),
  });
  const { data: lineData } = useQuery({
    queryKey: ['display-line', id],
    queryFn:  () => getLineByDisplay(id),
  });
  const { data: errData } = useQuery({
    queryKey: ['display-errors', id],
    queryFn:  async () => { const { getDisplayErrors } = await import('../../../../../lib/api'); return getDisplayErrors(id); },
    refetchInterval: 30_000,
  });

  const d      = data?.display;
  const line   = lineData?.line;
  const errors = errData?.errors || [];

  const volMut = useMutation({
    mutationFn: (vol) => setVolume(id, { volume_level: vol }),
    onSuccess:  () => qc.invalidateQueries({ queryKey: ['display', id] }),
  });
  const pwMut = useMutation({
    mutationFn: (pw) => resetDisplayPassword(id, { new_password: pw }),
    onSuccess:  () => { setPwModal(false); setNewPw(''); toast('Password updated'); },
    onError:    (e) => toast(e.message, 'danger'),
  });

  if (!d) return (
    <div style={{ padding:40, textAlign:'center' }}>
      <div className="spinner spinner--lg" style={{ margin:'0 auto' }} />
    </div>
  );

  const tempColor  = d.temperature_status === 'critical' ? 'var(--danger)'
                   : d.temperature_status === 'warning'  ? 'var(--warning)' : 'var(--success)';
  const uptimeHrs  = Math.floor((d.uptime_today_minutes || 0) / 60);
  const uptimeMins = (d.uptime_today_minutes || 0) % 60;
  const ERROR_COLORS = { playback:'warning', download:'warning', network:'danger', hardware:'danger', other:'muted' };

  return (
    <div>
      <div className="page-header">
        <div style={{ display:'flex', alignItems:'center', gap:12 }}>
          <Link href="/admin/displays"><Button variant="ghost" size="sm"><ArrowLeft size={16}/></Button></Link>
          <div>
            <h2>{d.display_name}</h2>
            <code style={{ fontSize:13, color:'var(--text-muted)' }}>{d.display_number}</code>
          </div>
        </div>
        <div style={{ display:'flex', gap:10, alignItems:'center' }}>
          <Button variant="ghost" size="sm" onClick={() => refetch()}><RefreshCw size={14}/> Refresh</Button>
          <Badge variant={d.status==='ONLINE'?'success':'danger'} dot>{d.status}</Badge>
        </div>
      </div>

      {/* Stat cards */}
      <div style={{ display:'grid', gridTemplateColumns:'repeat(auto-fit,minmax(160px,1fr))', gap:14, marginBottom:20 }}>
        <div style={{ background:'white', borderRadius:'var(--radius-lg)', padding:'16px 18px', boxShadow:'var(--shadow-sm)' }}>
          <div style={{ fontSize:11, color:'var(--text-muted)', fontWeight:600, textTransform:'uppercase', marginBottom:6 }}>Status</div>
          <Badge variant={d.status==='ONLINE'?'success':'danger'} dot>{d.status}</Badge>
          <div style={{ fontSize:12, color:'var(--text-muted)', marginTop:6 }}>{fmt.ago(d.last_heartbeat)}</div>
        </div>
        <div style={{ background:'white', borderRadius:'var(--radius-lg)', padding:'16px 18px', boxShadow:'var(--shadow-sm)' }}>
          <div style={{ fontSize:11, color:'var(--text-muted)', fontWeight:600, textTransform:'uppercase', marginBottom:6 }}>Temperature</div>
          <div style={{ display:'flex', alignItems:'center', gap:6 }}>
            <Thermometer size={18} color={tempColor}/>
            <span style={{ fontSize:20, fontWeight:800, color: d.temperature ? tempColor : 'var(--text-muted)' }}>{d.temperature||'—'}</span>
          </div>
          {d.temperature_status && <div style={{ fontSize:12, color:tempColor, marginTop:4, textTransform:'capitalize', fontWeight:600 }}>{d.temperature_status}</div>}
        </div>
        <div style={{ background:'white', borderRadius:'var(--radius-lg)', padding:'16px 18px', boxShadow:'var(--shadow-sm)' }}>
          <div style={{ fontSize:11, color:'var(--text-muted)', fontWeight:600, textTransform:'uppercase', marginBottom:6 }}>Uptime Today</div>
          <div style={{ fontSize:20, fontWeight:800, color:'var(--text-heading)' }}>{d.uptime_today_minutes ? `${uptimeHrs}h ${uptimeMins}m` : '—'}</div>
        </div>
        <div style={{ background:'white', borderRadius:'var(--radius-lg)', padding:'16px 18px', boxShadow:'var(--shadow-sm)' }}>
          <div style={{ fontSize:11, color:'var(--text-muted)', fontWeight:600, textTransform:'uppercase', marginBottom:6 }}>Content Loops</div>
          <div style={{ fontSize:20, fontWeight:800, color:'var(--text-heading)' }}>{d.content_loops_today||0}</div>
        </div>
        <div style={{ background:'white', borderRadius:'var(--radius-lg)', padding:'16px 18px', boxShadow:'var(--shadow-sm)' }}>
          <div style={{ fontSize:11, color:'var(--text-muted)', fontWeight:600, textTransform:'uppercase', marginBottom:6 }}>Storage Free</div>
          <div style={{ fontSize:20, fontWeight:800, color:'var(--text-heading)' }}>{d.storage_available||'—'}</div>
        </div>
      </div>

      <div className="two-col" style={{ marginBottom:20 }}>

        {/* Production Line Info — NEW */}
        <Card title="Production Line" subtitle="Which line this TV belongs to">
          {line ? (
            <div>
              <div style={{ display:'flex', alignItems:'center', gap:12, padding:'14px 16px', background:'var(--primary-10)', borderRadius:'var(--radius-md)', marginBottom:12 }}>
                <div style={{ width:40, height:40, borderRadius:10, background:'var(--primary)', display:'flex', alignItems:'center', justifyContent:'center', flexShrink:0 }}>
                  <GitBranch size={18} color="white"/>
                </div>
                <div>
                  <div style={{ fontWeight:700, fontSize:15, color:'var(--text-heading)' }}>{line.production_line_name}</div>
                  <div style={{ fontSize:12, color:'var(--text-muted)', marginTop:2 }}>{line.description || 'No description'}</div>
                </div>
                <Badge variant={line.active_line?'success':'muted'} style={{ marginLeft:'auto' }}>{line.active_line?'Active':'Inactive'}</Badge>
              </div>

              {/* Assigned Employee */}
              <div style={{ display:'flex', alignItems:'center', gap:12, padding:'12px 14px', background:'var(--bg-main)', borderRadius:'var(--radius-sm)' }}>
                <div style={{ width:34, height:34, borderRadius:'50%', background:'var(--secondary)', display:'flex', alignItems:'center', justifyContent:'center', flexShrink:0 }}>
                  <User size={16} color="white"/>
                </div>
                <div>
                  <div style={{ fontSize:12, color:'var(--text-muted)', fontWeight:600 }}>Assigned Employee</div>
                  <div style={{ fontSize:14, fontWeight:700, color:'var(--text-heading)', marginTop:2 }}>
                    {line.assigned_employee || <span style={{ color:'var(--text-muted)', fontWeight:400 }}>None assigned</span>}
                  </div>
                </div>
              </div>

              <div style={{ marginTop:12 }}>
                <Link href={`/admin/production-lines/${line.id}`}>
                  <Button variant="secondary" size="sm" style={{ width:'100%' }}>
                    <GitBranch size={13}/> Manage Line
                  </Button>
                </Link>
              </div>
            </div>
          ) : (
            <div className="empty" style={{ padding:'24px 0' }}>
              <div style={{ fontSize:32, marginBottom:8 }}>🔗</div>
              <div className="empty__title">Not assigned to any line</div>
              <p style={{ fontSize:13, marginTop:4 }}>Go to Production Lines to assign this display</p>
            </div>
          )}
        </Card>

        {/* Volume + Actions */}
        <div style={{ display:'flex', flexDirection:'column', gap:16 }}>
          <Card title="Volume Control" flat>
            <div style={{ display:'flex', alignItems:'center', gap:12, marginTop:8 }}>
              <Volume2 size={20} color="var(--primary)"/>
              <input type="range" min={0} max={100} value={d.volume_level||0}
                onChange={e => volMut.mutate(Number(e.target.value))}
                style={{ flex:1, accentColor:'var(--primary)', height:6 }}/>
              <span style={{ fontWeight:700, fontSize:18, minWidth:40, color:'var(--text-heading)' }}>{d.volume_level||0}%</span>
            </div>
            <div style={{ marginTop:12, display:'flex', gap:8 }}>
              {[0,25,50,75,100].map(v => (
                <Button key={v} variant={d.volume_level===v?'primary':'secondary'} size="sm" onClick={() => volMut.mutate(v)}>{v}%</Button>
              ))}
            </div>
          </Card>
          <Card title="Actions" flat>
            <Button variant="secondary" onClick={() => setPwModal(true)} style={{ width:'100%' }}>
              <Key size={14}/> Reset Display Password
            </Button>
          </Card>
        </div>
      </div>

      {/* Active Assignments + file list */}
      <Card title="Active Assignments" style={{ marginBottom:20 }}>
        <div className="table-wrap">
          <table className="table">
            <thead><tr><th>File</th><th>Type</th><th>Start</th><th>End</th><th>Duration</th><th>Status</th></tr></thead>
            <tbody>
              {(asgData?.assignments||[]).map(a => (
                <tr key={a.id}>
                  <td>
                    <div style={{ display:'flex', alignItems:'center', gap:8 }}>
                      <span style={{ fontSize:16 }}>{FILE_TYPE_ICON[a.file_type]||'📄'}</span>
                      <div className="table__name">{a.file_name}</div>
                    </div>
                  </td>
                  <td><Badge variant="primary">{a.file_type}</Badge></td>
                  <td style={{ fontSize:12 }}>{fmt.date(a.start_date)}</td>
                  <td style={{ fontSize:12 }}>{a.end_date === '2099-12-31' ? <span style={{ color:'var(--success)' }}>No expiry</span> : fmt.date(a.end_date)}</td>
                  <td style={{ fontSize:12 }}>{a.duration_seconds ? `${a.duration_seconds}s` : '—'}</td>
                  <td><Badge variant={a.is_active?'success':'muted'}>{a.is_active?'Active':'Inactive'}</Badge></td>
                </tr>
              ))}
              {!(asgData?.assignments?.length) && (
                <tr><td colSpan={6}><div className="empty"><div className="empty__title">No active assignments</div></div></td></tr>
              )}
            </tbody>
          </table>
        </div>
      </Card>

      {/* Error Logs */}
      <Card title="Recent Error Logs" subtitle="Last 50 errors reported by this display">
        {errors.length === 0 ? (
          <div className="empty" style={{ padding:'32px 0' }}>
            <div style={{ fontSize:32, marginBottom:8 }}>✅</div>
            <div className="empty__title">No errors reported</div>
          </div>
        ) : (
          <div className="table-wrap">
            <table className="table">
              <thead><tr><th>Type</th><th>Message</th><th>When</th></tr></thead>
              <tbody>
                {errors.map(e => (
                  <tr key={e.id}>
                    <td><Badge variant={ERROR_COLORS[e.error_type]||'muted'}>{e.error_type}</Badge></td>
                    <td style={{ fontSize:13, maxWidth:400 }}>{e.error_message||'—'}</td>
                    <td style={{ fontSize:12, color:'var(--text-muted)' }}>{fmt.ago(e.occurred_at)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </Card>

      {/* Password Modal */}
      <Modal open={pwModal} onClose={() => setPwModal(false)} title="Reset Display Password"
        footer={<>
          <Button variant="secondary" onClick={() => setPwModal(false)}>Cancel</Button>
          <Button variant="primary" loading={pwMut.isPending} onClick={() => pwMut.mutate(newPw)}>Update</Button>
        </>}>
        <Field label="New Password (min 6 chars)">
          <Input type="password" value={newPw} onChange={e => setNewPw(e.target.value)} placeholder="Enter new password"/>
        </Field>
      </Modal>
    </div>
  );
}
// loading.js — skeleton shown while page data loads
export default function Loading() {
  return (
    <div>
      <div style={{display:'flex',justifyContent:'space-between',alignItems:'center',marginBottom:24}}>
        <div><div className="skeleton" style={{width:200,height:28,marginBottom:8}} /><div className="skeleton" style={{width:140,height:16}} /></div>
        <div className="skeleton" style={{width:120,height:40}} />
      </div>
      <div style={{display:'grid',gridTemplateColumns:'repeat(auto-fit,minmax(200px,1fr))',gap:16,marginBottom:24}}>
        {[...Array(4)].map((_,i)=><div key={i} className="skeleton" style={{height:100,borderRadius:20}} />)}
      </div>
      <div className="skeleton" style={{height:300,borderRadius:20}} />
    </div>
  );
}
// src/app/(admin)/admin/displays/page.js
'use client';
import { useState } from 'react';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { getDisplays, getDisplayLimit, createDisplay, updateDisplay, deleteDisplay, setVolume } from '../../../../lib/api';
import { fmt } from '../../../../lib/utils';
import Badge from '../../../../components/ui/Badge';
import Button from '../../../../components/ui/Button';
import Card from '../../../../components/ui/Card';
import Modal from '../../../../components/ui/Modal';
import ConfirmModal from '../../../../components/ui/ConfirmModal';
import ProgressBar from '../../../../components/ui/ProgressBar';
import { Field, Input } from '../../../../components/ui/Input';
import { useToast } from '../../../../components/ui/Toast';
import { Plus, Trash2, Volume2, Edit, Monitor, AlertTriangle, Thermometer } from 'lucide-react';
import Link from 'next/link';

export default function DisplaysPage() {
  const toast = useToast();
  const qc    = useQueryClient();
  const inv   = () => {
    qc.invalidateQueries({ queryKey: ['displays'] });
    qc.invalidateQueries({ queryKey: ['display-limit'] });
  };

  const { data, isLoading } = useQuery({ queryKey: ['displays'],      queryFn: getDisplays,    refetchInterval: 15_000 });
  const { data: limitData } = useQuery({ queryKey: ['display-limit'], queryFn: getDisplayLimit });

  const displays  = data?.displays || [];
  const limit     = limitData || { current: displays.length, max: 0, canAdd: true };
  const usedPct   = limit.max > 0 ? Math.round((limit.current / limit.max) * 100) : 0;

  const [createModal, setCreateModal] = useState(false);
  const [editModal,   setEditModal]   = useState(null);
  const [deleteModal, setDeleteModal] = useState(null);
  const [copied,      setCopied]      = useState(null);
  const [form, setForm] = useState({ display_name:'', display_number:'', display_password:'' });
  const [editName, setEditName] = useState('');

  const setF = k => e => setForm(f => ({ ...f, [k]: e.target.value }));

  const copyToClipboard = (text, id) => {
    navigator.clipboard.writeText(text).then(() => {
      setCopied(id);
      setTimeout(() => setCopied(null), 2000);
    });
  };

  const createMut = useMutation({
    mutationFn: createDisplay,
    onSuccess: () => {
      inv();
      setCreateModal(false);
      setForm({ display_name:'', display_number:'', display_password:'' });
      toast('Display created!');
    },
    onError: (e) => toast(e.message, 'danger'),
  });

  const editMut = useMutation({
    mutationFn: ({ id, name }) => updateDisplay(id, { display_name: name }),
    onSuccess: () => { inv(); setEditModal(null); toast('Display renamed'); },
    onError:   (e) => toast(e.message, 'danger'),
  });

  const deleteMut = useMutation({
    mutationFn: (id) => deleteDisplay(id),
    onSuccess: () => { inv(); setDeleteModal(null); toast('Display deleted'); },
    onError:   (e) => toast(e.message, 'danger'),
  });

  const volMut = useMutation({
    mutationFn: ({ id, vol }) => setVolume(id, { volume_level: vol }),
    onSuccess: inv,
  });

  const online  = displays.filter(d => d.status === 'ONLINE').length;
  const offline = displays.length - online;

  const tempColor = (s) =>
    s === 'critical' ? 'var(--danger)' : s === 'warning' ? 'var(--warning)' : 'var(--success)';

  return (
    <div>
      <div className="page-header">
        <div>
          <h2>Displays</h2>
          <p>
            {displays.length} total ·{' '}
            <span style={{ color:'var(--success)', fontWeight:600 }}>{online} online</span>
            {offline > 0 && <> · <span style={{ color:'var(--danger)', fontWeight:600 }}>{offline} offline</span></>}
          </p>
        </div>
        <div style={{ display:'flex', alignItems:'center', gap:16 }}>
          {/* Display limit counter */}
          {limit.max > 0 && (
            <div style={{ textAlign:'right' }}>
              <div style={{ fontSize:13, fontWeight:600, color: usedPct >= 100 ? 'var(--danger)' : 'var(--text-heading)' }}>
                {limit.current} / {limit.max} displays
              </div>
              <div style={{ width:100, marginTop:4 }}>
                <ProgressBar value={usedPct} max={100} size="sm" />
              </div>
            </div>
          )}
          <Button
            variant="primary"
            onClick={() => setCreateModal(true)}
            disabled={!limit.canAdd}
            title={!limit.canAdd ? `Limit reached (${limit.current}/${limit.max}). Ask Super Admin to increase allocation.` : ''}
          >
            <Plus size={16} /> Add Display
          </Button>
        </div>
      </div>

      {/* Limit reached warning */}
      {!limit.canAdd && (
        <div style={{ background:'var(--warning-10)', border:'1px solid var(--warning)', borderRadius:'var(--radius-md)', padding:'12px 16px', marginBottom:20, display:'flex', gap:10, fontSize:13 }}>
          <AlertTriangle size={16} color="var(--warning)" style={{ flexShrink:0, marginTop:2 }} />
          <span style={{ color:'var(--warning)', fontWeight:600 }}>
            Display limit reached ({limit.current}/{limit.max}). Contact your Super Admin to increase your allocation.
          </span>
        </div>
      )}

      {/* Summary stat cards */}
      <div style={{ display:'grid', gridTemplateColumns:'repeat(3,1fr)', gap:14, marginBottom:24 }}>
        {[
          { label:'Total Displays', value: displays.length, color:'var(--primary)',  icon:'📺' },
          { label:'Online',         value: online,          color:'var(--success)',  icon:'🟢' },
          { label:'Offline',        value: offline,         color:'var(--danger)',   icon:'🔴' },
        ].map(({ label, value, color, icon }) => (
          <div key={label} style={{ background:'white', borderRadius:'var(--radius-lg)', padding:'16px 20px', boxShadow:'var(--shadow-sm)', display:'flex', alignItems:'center', gap:14 }}>
            <div style={{ width:44, height:44, borderRadius:'50%', background:`${color}18`, display:'flex', alignItems:'center', justifyContent:'center', fontSize:22 }}>
              {icon}
            </div>
            <div>
              <div style={{ fontSize:28, fontWeight:800, color:'var(--text-heading)' }}>{value}</div>
              <div style={{ fontSize:12, color:'var(--text-muted)', fontWeight:600 }}>{label}</div>
            </div>
          </div>
        ))}
      </div>

      {/* Display cards grid */}
      <div style={{ display:'grid', gridTemplateColumns:'repeat(auto-fill,minmax(280px,1fr))', gap:16 }}>
        {isLoading && [...Array(4)].map((_,i) => (
          <div key={i} className="skeleton" style={{ height:220, borderRadius:'var(--radius-lg)' }} />
        ))}

        {displays.map(d => (
          <Card key={d.id} style={{ position:'relative', overflow:'hidden' }}>
            {/* Status indicator bar at top */}
            <div style={{
              position:'absolute', top:0, left:0, right:0, height:4,
              background: d.status === 'ONLINE' ? 'var(--success)' : 'var(--danger)',
            }} />

            <div style={{ display:'flex', alignItems:'flex-start', justifyContent:'space-between', marginBottom:12, marginTop:8 }}>
              <div style={{ flex:1, minWidth:0 }}>
                <div style={{ fontWeight:700, fontSize:15, color:'var(--text-heading)', overflow:'hidden', textOverflow:'ellipsis', whiteSpace:'nowrap' }}>
                  {d.display_name}
                </div>
                <code style={{ fontSize:12, color:'var(--text-muted)' }}>{d.display_number}</code>
              </div>
              <Badge variant={d.status === 'ONLINE' ? 'success' : 'danger'} dot>
                {d.status}
              </Badge>
            </div>

            {/* Metrics row */}
            <div style={{ display:'flex', gap:8, marginBottom:12, flexWrap:'wrap' }}>
              {d.temperature && (
                <div style={{ display:'flex', alignItems:'center', gap:4, fontSize:12, fontWeight:600, color: tempColor(d.temperature_status) }}>
                  <Thermometer size={12} />
                  {d.temperature}
                </div>
              )}
              {d.uptime_today_minutes > 0 && (
                <div style={{ fontSize:12, color:'var(--text-muted)' }}>
                  ⏱ {Math.floor(d.uptime_today_minutes/60)}h {d.uptime_today_minutes%60}m uptime
                </div>
              )}
              {d.content_loops_today > 0 && (
                <div style={{ fontSize:12, color:'var(--text-muted)' }}>
                  🔁 {d.content_loops_today} loops
                </div>
              )}
            </div>

            {/* Last heartbeat */}
            {d.last_heartbeat && (
              <div style={{ fontSize:12, color:'var(--text-muted)', marginBottom:10 }}>
                Last seen: {fmt.ago(d.last_heartbeat)}
              </div>
            )}

            {/* Storage available */}
            {d.storage_available && (
              <div style={{ fontSize:12, color:'var(--text-muted)', marginBottom:10 }}>
                📦 {d.storage_available} free on TV
              </div>
            )}

            {/* Volume slider */}
            <div style={{ display:'flex', alignItems:'center', gap:8, marginBottom:14 }}>
              <Volume2 size={13} color="var(--text-muted)" />
              <input
                type="range" min={0} max={100} value={d.volume_level || 0}
                onChange={e => volMut.mutate({ id: d.id, vol: Number(e.target.value) })}
                style={{ flex:1, accentColor:'var(--primary)', height:4 }}
              />
              <span style={{ fontSize:12, minWidth:32, color:'var(--text-muted)' }}>{d.volume_level || 0}%</span>
            </div>

            {/* Action buttons */}
            <div style={{ display:'flex', gap:8 }}>
              <Link href={`/admin/displays/${d.id}`} style={{ flex:1 }}>
                <Button variant="secondary" size="sm" style={{ width:'100%' }}>
                  <Monitor size={13} /> Details
                </Button>
              </Link>
              <Button variant="ghost" size="sm" title="Rename" onClick={() => { setEditModal(d); setEditName(d.display_name); }}>
                <Edit size={13} />
              </Button>
              <Button variant="ghost" size="sm" onClick={() => setDeleteModal(d)}>
                <Trash2 size={13} color="var(--danger)" />
              </Button>
            </div>
          </Card>
        ))}

        {!isLoading && displays.length === 0 && (
          <Card style={{ gridColumn:'1/-1' }}>
            <div className="empty">
              <div className="empty__icon">📺</div>
              <div className="empty__title">No displays yet</div>
              <p>Add your first TV display to get started.</p>
              {limit.canAdd && (
                <Button variant="primary" style={{ marginTop:16 }} onClick={() => setCreateModal(true)}>
                  <Plus size={16} /> Add Display
                </Button>
              )}
            </div>
          </Card>
        )}
      </div>

      {/* Create modal */}
      <Modal open={createModal} onClose={() => setCreateModal(false)} title="Add New Display"
        footer={<>
          <Button variant="secondary" onClick={() => setCreateModal(false)}>Cancel</Button>
          <Button variant="primary" loading={createMut.isPending} onClick={() => createMut.mutate(form)}>
            Create Display
          </Button>
        </>}>
        <div className="form-grid">
          <Field label="Display Name *" hint="Human-readable label e.g. Reception Screen">
            <Input placeholder="e.g. Factory Floor TV" value={form.display_name} onChange={setF('display_name')} />
          </Field>
          <Field label="Display Number *"
            hint={displays.length > 0
              ? `Already used: ${displays.map(d => d.display_number).join(', ')} — pick a different number`
              : 'e.g. DISP-001 — used to match media filenames'}>
            <Input placeholder="e.g. DISP-001" value={form.display_number} onChange={setF('display_number')} />
          </Field>
          <Field label="Display Password *" hint="TV device uses this to authenticate">
            <Input type="password" placeholder="Min 6 characters" value={form.display_password} onChange={setF('display_password')} />
          </Field>
          <div style={{ background:'var(--primary-10)', padding:'12px 14px', borderRadius:'var(--radius-sm)', fontSize:13, color:'var(--primary)', fontWeight:500 }}>
            💡 This will use 1 GB of your storage allocation.
          </div>
        </div>
      </Modal>

      {/* Edit modal */}
      <Modal open={!!editModal} onClose={() => setEditModal(null)} title="Rename Display" size="sm"
        footer={<>
          <Button variant="secondary" onClick={() => setEditModal(null)}>Cancel</Button>
          <Button variant="primary" loading={editMut.isPending} onClick={() => editMut.mutate({ id: editModal.id, name: editName })}>
            Save
          </Button>
        </>}>
        <Field label="New Display Name">
          <Input value={editName} onChange={e => setEditName(e.target.value)} placeholder="Enter new name" />
        </Field>
      </Modal>

      {/* Delete confirm */}
      <ConfirmModal
        open={!!deleteModal} onClose={() => setDeleteModal(null)}
        title="Delete Display"
        message={`Delete "${deleteModal?.display_name}" (${deleteModal?.display_number})? This cannot be undone.`}
        loading={deleteMut.isPending}
        onConfirm={() => deleteMut.mutate(deleteModal.id)}
      />
    </div>
  );
}
// src/app/(admin)/admin/media/[folder]/page.js
'use client';
import { useState } from 'react';
import { useParams } from 'next/navigation';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { getFolderFiles, deleteMediaFile, reorderFiles, renameFolder } from '../../../../../lib/api';
import { fmt } from '../../../../../lib/utils';
import Card from '../../../../../components/ui/Card';
import Badge from '../../../../../components/ui/Badge';
import Button from '../../../../../components/ui/Button';
import ConfirmModal from '../../../../../components/ui/ConfirmModal';
import Modal from '../../../../../components/ui/Modal';
import { Field, Input } from '../../../../../components/ui/Input';
import { useToast } from '../../../../../components/ui/Toast';
import { ArrowLeft, Trash2, ArrowUp, ArrowDown, Edit, X, Play } from 'lucide-react';
import Link from 'next/link';

const BASE_URL = process.env.NEXT_PUBLIC_API_URL || 'http://localhost:5004';

const TYPE_COLOR = { video:'primary', image:'success', pdf:'warning', presentation:'secondary' };
const TYPE_LABEL = { video:'Video', image:'Image', pdf:'PDF', presentation:'Slides' };

// Build preview URL via the proxy for images and videos
const getPreviewUrl = (file) => {
  if (!file?.file_path) return null;
  // file_path stored as: upload/dbname/folder/filename
  // backend serves static files at /uploads/...
  const parts = file.file_path.split('/');
  // Remove leading 'upload' segment if present, use /uploads/
  const cleanPath = parts[0] === 'upload' ? parts.slice(1).join('/') : parts.join('/');
  return `/api/logo?path=/uploads/${cleanPath}`;
};

// Thumbnail component — shows actual image or type icon card
function FileThumbnail({ file, onClick }) {
  const [imgError, setImgError] = useState(false);
  const url = getPreviewUrl(file);

  if (file.file_type === 'image' && url && !imgError) {
    return (
      <div onClick={onClick} style={{ width:56, height:56, borderRadius:8, overflow:'hidden', cursor:'pointer', flexShrink:0, border:'1px solid var(--border)', position:'relative' }}>
        <img
          src={url}
          alt={file.file_name}
          style={{ width:'100%', height:'100%', objectFit:'cover' }}
          onError={() => setImgError(true)}
        />
        <div style={{ position:'absolute', inset:0, background:'rgba(0,0,0,0)', transition:'background .15s' }}
          onMouseEnter={e => e.currentTarget.style.background='rgba(0,0,0,.3)'}
          onMouseLeave={e => e.currentTarget.style.background='rgba(0,0,0,0)'}
        />
      </div>
    );
  }

  const iconMap = { video:'🎬', image:'🖼️', pdf:'📄', presentation:'📊' };
  const bgMap   = { video:'#EFF6FF', image:'#F0FDF4', pdf:'#FFF7ED', presentation:'#FAF5FF' };
  const colorMap= { video:'#3B82F6', image:'#22C55E', pdf:'#F97316', presentation:'#A855F7' };

  return (
    <div onClick={onClick} style={{
      width:56, height:56, borderRadius:8, flexShrink:0, cursor: file.file_type==='video' ? 'pointer' : 'default',
      background: bgMap[file.file_type] || '#F9FAFB',
      display:'flex', alignItems:'center', justifyContent:'center',
      fontSize:28, border:`1px solid ${colorMap[file.file_type]}30`,
    }}>
      {iconMap[file.file_type] || '📄'}
    </div>
  );
}

// Full-screen preview modal
function PreviewModal({ file, onClose }) {
  if (!file) return null;
  const url = getPreviewUrl(file);

  return (
    <div onClick={onClose} style={{
      position:'fixed', inset:0, background:'rgba(0,0,0,.85)', zIndex:1000,
      display:'flex', alignItems:'center', justifyContent:'center', padding:24,
    }}>
      <div onClick={e => e.stopPropagation()} style={{ position:'relative', maxWidth:'90vw', maxHeight:'85vh' }}>
        <button onClick={onClose} style={{
          position:'absolute', top:-40, right:0, color:'white', background:'none', border:'none', cursor:'pointer', fontSize:24,
        }}>
          <X size={24} />
        </button>
        <div style={{ fontSize:13, color:'rgba(255,255,255,.7)', marginBottom:8, textAlign:'center' }}>{file.file_name}</div>

        {file.file_type === 'image' && url && (
          <img src={url} alt={file.file_name} style={{ maxWidth:'85vw', maxHeight:'80vh', borderRadius:8, objectFit:'contain' }} />
        )}
        {file.file_type === 'video' && url && (
          <video controls autoPlay style={{ maxWidth:'85vw', maxHeight:'80vh', borderRadius:8 }}>
            <source src={url} />
            Your browser does not support video playback.
          </video>
        )}
        {(file.file_type === 'pdf' || file.file_type === 'presentation') && (
          <div style={{ background:'white', borderRadius:8, padding:48, textAlign:'center' }}>
            <div style={{ fontSize:64, marginBottom:16 }}>{file.file_type === 'pdf' ? '📄' : '📊'}</div>
            <div style={{ fontWeight:700, fontSize:18, marginBottom:8 }}>{file.file_name}</div>
            <div style={{ color:'#6B7280', marginBottom:16 }}>{fmt.bytes(file.file_size_mb)} · {TYPE_LABEL[file.file_type]}</div>
            <a href={url} target="_blank" rel="noreferrer"
              style={{ color:'var(--primary)', fontWeight:600, fontSize:14 }}>Open file →</a>
          </div>
        )}
      </div>
    </div>
  );
}

export default function FolderDetailPage() {
  const { folder } = useParams();
  const toast = useToast();
  const qc    = useQueryClient();
  const inv   = () => qc.invalidateQueries({ queryKey: ['folder-files', folder] });

  const { data } = useQuery({ queryKey: ['folder-files', folder], queryFn: () => getFolderFiles(folder) });
  const files = data?.files || [];

  const [deleteModal, setDeleteModal] = useState(null);
  const [renameModal, setRenameModal] = useState(false);
  const [previewFile, setPreviewFile] = useState(null);
  const [newName,     setNewName]     = useState('');
  const [localOrder,  setLocalOrder]  = useState(null);

  const orderedFiles = localOrder
    ? localOrder.map(id => files.find(f => f.id === id)).filter(Boolean)
    : [...files].sort((a,b) => (a.sequence||0) - (b.sequence||0));

  const deleteMut = useMutation({
    mutationFn: (id) => deleteMediaFile(id),
    onSuccess: () => { inv(); setDeleteModal(null); toast('File deleted'); },
    onError:   (e) => toast(e.message, 'danger'),
  });

  const reorderMut = useMutation({
    mutationFn: (order) => reorderFiles({ order }),
    onSuccess: () => { inv(); setLocalOrder(null); toast('Order saved!'); },
    onError:   (e) => toast(e.message, 'danger'),
  });

  const renameMut = useMutation({
    mutationFn: () => renameFolder(folder, { new_name: newName }),
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: ['folders'] });
      toast(`Renamed to "${newName}"`);
      setRenameModal(false);
      window.location.href = `/admin/media/${newName.toLowerCase().trim()}`;
    },
    onError: (e) => toast(e.message, 'danger'),
  });

  const moveFile = (idx, dir) => {
    const ids = orderedFiles.map(f => f.id);
    const swapIdx = idx + dir;
    if (swapIdx < 0 || swapIdx >= ids.length) return;
    [ids[idx], ids[swapIdx]] = [ids[swapIdx], ids[idx]];
    setLocalOrder(ids);
  };

  const saveOrder = () => {
    const order = orderedFiles.map((f, idx) => ({ id: f.id, sequence: idx + 1 }));
    reorderMut.mutate(order);
  };

  return (
    <div>
      <div className="page-header">
        <div style={{ display:'flex', alignItems:'center', gap:12 }}>
          <Link href="/admin/media"><Button variant="ghost" size="sm"><ArrowLeft size={16}/></Button></Link>
          <div>
            <h2>📁 {folder}</h2>
            <p>{files.length} files · Click thumbnails to preview</p>
          </div>
        </div>
        <div style={{ display:'flex', gap:10 }}>
          {localOrder && (
            <Button variant="primary" size="sm" loading={reorderMut.isPending} onClick={saveOrder}>Save Order</Button>
          )}
          <Button variant="secondary" size="sm" onClick={() => { setNewName(folder); setRenameModal(true); }}>
            <Edit size={14}/> Rename
          </Button>
        </div>
      </div>

      <div style={{ background:'var(--primary-10)', borderRadius:'var(--radius-md)', padding:'12px 16px', marginBottom:20, fontSize:13, color:'var(--primary)', fontWeight:500 }}>
        💡 Files matched to TVs by <strong>display_number</strong> in filename. E.g. <code>DISP-001-banner.jpg</code> → TV DISP-001
      </div>

      {/* File grid — thumbnails + list */}
      <Card>
        {/* Thumbnail grid for images */}
        {files.some(f => f.file_type === 'image') && (
          <div style={{ marginBottom:20 }}>
            <div style={{ fontSize:13, fontWeight:600, color:'var(--text-muted)', marginBottom:10, textTransform:'uppercase', letterSpacing:'.06em' }}>
              Image Previews
            </div>
            <div style={{ display:'flex', flexWrap:'wrap', gap:10 }}>
              {orderedFiles.filter(f => f.file_type === 'image').map(f => (
                <div key={f.id} style={{ textAlign:'center' }}>
                  <div style={{ width:80, height:80, borderRadius:8, overflow:'hidden', cursor:'pointer', border:'2px solid var(--border)', transition:'border-color .15s' }}
                    onClick={() => setPreviewFile(f)}
                    onMouseEnter={e => e.currentTarget.style.borderColor='var(--primary)'}
                    onMouseLeave={e => e.currentTarget.style.borderColor='var(--border)'}
                  >
                    <img
                      src={getPreviewUrl(f)}
                      alt={f.file_name}
                      style={{ width:'100%', height:'100%', objectFit:'cover' }}
                      onError={e => { e.target.parentElement.innerHTML = '<div style="width:100%;height:100%;display:flex;align-items:center;justify-content:center;font-size:32px;background:#F0FDF4">🖼️</div>'; }}
                    />
                  </div>
                  <div style={{ fontSize:11, color:'var(--text-muted)', marginTop:4, maxWidth:80, overflow:'hidden', textOverflow:'ellipsis', whiteSpace:'nowrap' }}>{f.file_name}</div>
                </div>
              ))}
            </div>
          </div>
        )}

        {/* Full file list */}
        <div className="table-wrap">
          <table className="table">
            <thead>
              <tr><th>#</th><th>Preview</th><th>File</th><th>Type</th><th>Size</th><th>Uploaded</th><th>Order</th><th></th></tr>
            </thead>
            <tbody>
              {orderedFiles.map((f, idx) => (
                <tr key={f.id}>
                  <td>
                    <div style={{ width:28, height:28, borderRadius:'50%', background:'var(--primary)', color:'white', display:'flex', alignItems:'center', justifyContent:'center', fontSize:12, fontWeight:700 }}>
                      {idx + 1}
                    </div>
                  </td>
                  <td>
                    <FileThumbnail file={f} onClick={() => (f.file_type==='image'||f.file_type==='video') && setPreviewFile(f)} />
                  </td>
                  <td>
                    <div className="table__name">{f.file_name}</div>
                    {f.file_path && <div className="table__sub" style={{ fontSize:10 }}>{f.file_path.split('/').slice(-2).join('/')}</div>}
                  </td>
                  <td><Badge variant={TYPE_COLOR[f.file_type]||'primary'}>{TYPE_LABEL[f.file_type]||f.file_type}</Badge></td>
                  <td style={{ fontSize:13 }}>{fmt.bytes(f.file_size_mb)}</td>
                  <td style={{ fontSize:12, color:'var(--text-muted)' }}>{fmt.ago(f.created_at)}</td>
                  <td>
                    <div style={{ display:'flex', gap:4 }}>
                      <button disabled={idx===0} onClick={() => moveFile(idx,-1)}
                        style={{ padding:'3px 6px', border:'1px solid var(--border)', borderRadius:6, cursor:'pointer', background:'white', opacity:idx===0?.4:1 }}>
                        <ArrowUp size={12}/>
                      </button>
                      <button disabled={idx===orderedFiles.length-1} onClick={() => moveFile(idx,1)}
                        style={{ padding:'3px 6px', border:'1px solid var(--border)', borderRadius:6, cursor:'pointer', background:'white', opacity:idx===orderedFiles.length-1?.4:1 }}>
                        <ArrowDown size={12}/>
                      </button>
                    </div>
                  </td>
                  <td>
                    <Button variant="ghost" size="sm" onClick={() => setDeleteModal(f)}>
                      <Trash2 size={14} color="var(--danger)"/>
                    </Button>
                  </td>
                </tr>
              ))}
              {files.length === 0 && (
                <tr><td colSpan={8}><div className="empty"><div className="empty__title">No files in this folder</div></div></td></tr>
              )}
            </tbody>
          </table>
        </div>
      </Card>

      {/* Preview modal */}
      {previewFile && <PreviewModal file={previewFile} onClose={() => setPreviewFile(null)} />}

      {/* Rename modal */}
      <Modal open={renameModal} onClose={() => setRenameModal(false)} title="Rename Folder" size="sm"
        footer={<>
          <Button variant="secondary" onClick={() => setRenameModal(false)}>Cancel</Button>
          <Button variant="primary" loading={renameMut.isPending} onClick={() => renameMut.mutate()}>Rename</Button>
        </>}>
        <Field label="New Folder Name">
          <Input value={newName} onChange={e => setNewName(e.target.value)} placeholder="new-folder-name" />
        </Field>
      </Modal>

      <ConfirmModal open={!!deleteModal} onClose={() => setDeleteModal(null)}
        title="Delete File"
        message={`Delete "${deleteModal?.file_name}"?`}
        loading={deleteMut.isPending}
        onConfirm={() => deleteMut.mutate(deleteModal.id)} />
    </div>
  );
}
// loading.js — skeleton shown while page data loads
export default function Loading() {
  return (
    <div>
      <div style={{display:'flex',justifyContent:'space-between',alignItems:'center',marginBottom:24}}>
        <div><div className="skeleton" style={{width:200,height:28,marginBottom:8}} /><div className="skeleton" style={{width:140,height:16}} /></div>
        <div className="skeleton" style={{width:120,height:40}} />
      </div>
      <div style={{display:'grid',gridTemplateColumns:'repeat(auto-fit,minmax(200px,1fr))',gap:16,marginBottom:24}}>
        {[...Array(4)].map((_,i)=><div key={i} className="skeleton" style={{height:100,borderRadius:20}} />)}
      </div>
      <div className="skeleton" style={{height:300,borderRadius:20}} />
    </div>
  );
}
// src/app/(admin)/admin/media/page.js
'use client';
import { useState, useCallback } from 'react';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import Pagination from '../../../../components/ui/Pagination';
import { getFolders, uploadFiles, deleteFolder } from '../../../../lib/api';
import { fmt } from '../../../../lib/utils';
import Card from '../../../../components/ui/Card';
import Button from '../../../../components/ui/Button';
import Modal from '../../../../components/ui/Modal';
import ConfirmModal from '../../../../components/ui/ConfirmModal';
import { Field, Input } from '../../../../components/ui/Input';
import { useToast } from '../../../../components/ui/Toast';
import { Upload, Trash2, Plus, Info, FolderPlus } from 'lucide-react';
import Link from 'next/link';
import { useDropzone } from 'react-dropzone';

const ALLOWED = ['jpg','jpeg','png','gif','webp','mp4','mov','avi','pdf','pptx','ppt'];
const ALLOWED_MIME = [
  'image/jpeg','image/png','image/gif','image/webp',
  'video/mp4','video/quicktime','video/x-msvideo',
  'application/pdf',
  'application/vnd.ms-powerpoint',
  'application/vnd.openxmlformats-officedocument.presentationml.presentation',
];

const filterFiles = (files) => {
  const valid = [], rejected = [];
  files.forEach(f => {
    const ext = f.name.split('.').pop().toLowerCase();
    if (ALLOWED.includes(ext)) valid.push(f);
    else rejected.push(f.name);
  });
  return { valid, rejected };
};

const NamingGuide = ({ folderName, existingCount = 0 }) => {
  const base   = (folderName || 'foldername').toLowerCase().replace(/\s+/g, '-');
  const next   = existingCount + 1;
  const padded = String(next).padStart(3, '0');
  const next2  = String(next + 1).padStart(3, '0');
  return (
    <div style={{ background:'var(--primary-10)', border:'1px solid var(--primary)', borderRadius:'var(--radius-sm)', padding:'12px 14px', fontSize:12 }}>
      <div style={{ fontWeight:700, color:'var(--primary)', marginBottom:6, display:'flex', alignItems:'center', gap:6 }}>
        <Info size={13} /> File Naming Convention
      </div>
      <div style={{ color:'var(--text-body)', lineHeight:1.8 }}>
        Name files using your folder name as prefix:<br />
        <code style={{ background:'white', padding:'1px 6px', borderRadius:4, fontSize:12 }}>{base}-{padded}.mp4</code>
        {' '}
        <code style={{ background:'white', padding:'1px 6px', borderRadius:4, fontSize:12 }}>{base}-{next2}.pdf</code>
        {existingCount > 0 && (
          <span style={{ color:'var(--primary)', fontWeight:600, marginLeft:8 }}>→ Next: {base}-{padded}</span>
        )}
      </div>
      <div style={{ color:'var(--text-muted)', marginTop:4 }}>
        Files are matched to TVs by display number in filename. Example: <code>DISP-001</code> matches display DISP-001.
      </div>
    </div>
  );
};

export default function MediaPage() {
  const toast = useToast();
  const qc    = useQueryClient();
  const { data, isLoading } = useQuery({ queryKey: ['folders'], queryFn: getFolders });
  const folders = data?.folders || [];

  // ── Pagination ────────────────────────────────────────────
  const [_page, _setPage]   = useState(1);
  const PAGE_SIZE            = 12;
  const _total               = folders.length;
  const _totalPages          = Math.ceil(_total / PAGE_SIZE);
  const _paged               = folders.slice((_page - 1) * PAGE_SIZE, _page * PAGE_SIZE);

  const [uploadModal,   setUploadModal]   = useState(false);
  const [addFilesModal, setAddFilesModal] = useState(null);
  const [deleteModal,   setDeleteModal]   = useState(null);
  const [folderName,    setFolderName]    = useState('');
  const [files,         setFiles]         = useState([]);
  const [rejected,      setRejected]      = useState([]);
  const [uploading,     setUploading]     = useState(false);

  const onDrop = useCallback(accepted => {
    const { valid, rejected: bad } = filterFiles(accepted);
    setFiles(prev => [...prev, ...valid]);
    if (bad.length) setRejected(prev => [...prev, ...bad]);
  }, []);

  const { getRootProps, getInputProps, isDragActive } = useDropzone({ onDrop, noClick: false });

  const deleteMut = useMutation({
    mutationFn: (name) => deleteFolder(name),
    onSuccess: () => { qc.invalidateQueries({ queryKey: ['folders'] }); setDeleteModal(null); toast('Folder deleted'); },
    onError:   (e) => toast(e.message, 'danger'),
  });

  const openUpload = () => {
    setFolderName(''); setFiles([]); setRejected([]);
    setAddFilesModal(null);
    setUploadModal(true);
  };

  const openAddFiles = (folder) => {
    setFolderName(folder.folder_name); setFiles([]); setRejected([]);
    setAddFilesModal(folder);
    setUploadModal(true);
  };

  const handleUpload = async () => {
    if (!folderName.trim()) return toast('Folder name required', 'warning');
    if (files.length === 0) return toast('Select at least one file', 'warning');
    setUploading(true);
    try {
      const res = await uploadFiles(folderName.trim(), files);
      qc.invalidateQueries({ queryKey: ['folders'] });
      setUploadModal(false);
      setFolderName(''); setFiles([]); setRejected([]);
      let msg = `✅ Uploaded ${files.length} file(s) to "${folderName}"`;
      if (res.warning) msg += `\n⚠️ ${res.warning}`;
      toast(msg);
    } catch (e) {
      toast(e.message, 'danger');
    } finally {
      setUploading(false);
    }
  };

  const existingCount = addFilesModal?.file_count || 0;
  const modalTitle    = addFilesModal ? `Add Files to "${addFilesModal.folder_name}"` : 'Upload Media Files';

  return (
    <div>
      <div className="page-header">
        <div><h2>Media Bucket</h2><p>Upload and organise media files for your displays</p></div>
        <Button variant="primary" onClick={openUpload}><Upload size={16}/> Upload Files</Button>
      </div>

      {/* Folder grid */}
      <div style={{ display:'grid', gridTemplateColumns:'repeat(auto-fill,minmax(220px,1fr))', gap:16 }}>
        {isLoading && [...Array(4)].map((_,i) => (
          <div key={i} className="skeleton" style={{ height:130, borderRadius:'var(--radius-lg)' }}/>
        ))}

        {_paged.map(folder => (
          <Card key={folder.folder_name} flat style={{ transition:'all .18s' }}>
            <div style={{ display:'flex', alignItems:'flex-start', justifyContent:'space-between', marginBottom:12 }}>
              <div style={{ width:44, height:44, borderRadius:'var(--radius-md)', background:'var(--primary-10)',
                display:'flex', alignItems:'center', justifyContent:'center', fontSize:22 }}>
                📁
              </div>
              <div style={{ display:'flex', gap:4 }}>
                <Button variant="ghost" size="sm" title="Add more files" onClick={() => openAddFiles(folder)}>
                  <Plus size={13} color="var(--primary)"/>
                </Button>
                <Button variant="ghost" size="sm" onClick={e => { e.preventDefault(); setDeleteModal(folder); }}>
                  <Trash2 size={13} color="var(--danger)"/>
                </Button>
              </div>
            </div>
            <Link href={`/admin/media/${folder.folder_name}`}>
              <div style={{ fontWeight:700, fontSize:14, color:'var(--text-heading)', marginBottom:4 }}>
                {folder.folder_name}
              </div>
              <div style={{ fontSize:12, color:'var(--text-muted)' }}>
                {folder.file_count} files · {fmt.bytes(folder.total_size_mb || 0)}
              </div>
            </Link>
          </Card>
        ))}

        {!isLoading && folders.length === 0 && (
          <Card style={{ gridColumn:'1/-1' }}>
            <div className="empty">
              <div className="empty__icon">📁</div>
              <div className="empty__title">No folders yet</div>
              <p>Upload your first media files to create a folder</p>
              <Button variant="primary" style={{ marginTop:12 }} onClick={openUpload}>Upload Files</Button>
            </div>
          </Card>
        )}
      </div>

      {/* Pagination — below the grid */}
      <Pagination
        page={_page}
        totalPages={_totalPages}
        total={_total}
        pageSize={PAGE_SIZE}
        onPage={p => _setPage(p)}
      />

      {/* Upload / Add files modal */}
      <Modal open={uploadModal}
        onClose={() => { if (!uploading) { setUploadModal(false); setAddFilesModal(null); } }}
        title={modalTitle}
        footer={<>
          <Button variant="secondary" onClick={() => { setUploadModal(false); setAddFilesModal(null); }} disabled={uploading}>
            Cancel
          </Button>
          <Button variant="primary" loading={uploading} onClick={handleUpload}>
            Upload {files.length ? `(${files.length} files)` : ''}
          </Button>
        </>}>
        <div className="form-grid">
          <Field label="Folder Name *" hint={addFilesModal ? 'Adding to existing folder — name is locked' : 'Files will be grouped in this folder'}>
            <Input
              placeholder="e.g. tata-promo"
              value={folderName}
              onChange={e => !addFilesModal && setFolderName(e.target.value)}
              readOnly={!!addFilesModal}
              style={{ background: addFilesModal ? 'var(--bg-main)' : undefined }}
            />
          </Field>

          {folderName && <NamingGuide folderName={folderName} existingCount={existingCount}/>}

          {rejected.length > 0 && (
            <div style={{ background:'var(--warning-10)', border:'1px solid var(--warning)', borderRadius:'var(--radius-sm)', padding:'10px 14px', fontSize:12 }}>
              <div style={{ fontWeight:700, color:'var(--warning)', marginBottom:4 }}>⚠️ {rejected.length} unsupported file(s) skipped:</div>
              <div style={{ color:'var(--text-muted)' }}>{rejected.join(', ')}</div>
              <div style={{ marginTop:4 }}>Allowed: {ALLOWED.join(', ')}</div>
            </div>
          )}

          <div {...getRootProps()} style={{
            border:`2px dashed ${isDragActive ? 'var(--primary)' : 'var(--border)'}`,
            borderRadius:'var(--radius-md)', padding:28, textAlign:'center', cursor:'pointer',
            background: isDragActive ? 'var(--primary-10)' : 'var(--bg-main)', transition:'all .18s',
          }}>
            <input {...getInputProps()}/>
            <div style={{ fontSize:28, marginBottom:8 }}>📥</div>
            <p style={{ fontSize:14, fontWeight:600, color:'var(--text-heading)' }}>
              {isDragActive ? 'Drop files here...' : 'Drag files here or click to browse'}
            </p>
            <p style={{ fontSize:12, color:'var(--text-muted)', marginTop:4 }}>
              {ALLOWED.join(' · ')}
            </p>
          </div>

          {files.length > 0 && (
            <div style={{ maxHeight:160, overflowY:'auto', display:'flex', flexDirection:'column', gap:6 }}>
              {files.map((f, i) => (
                <div key={i} style={{ display:'flex', alignItems:'center', gap:10, padding:'8px 12px',
                  background:'var(--bg-main)', borderRadius:'var(--radius-sm)', fontSize:13 }}>
                  <span>📄</span>
                  <span style={{ flex:1, overflow:'hidden', textOverflow:'ellipsis', whiteSpace:'nowrap' }}>{f.name}</span>
                  <span style={{ color:'var(--text-muted)', flexShrink:0 }}>{(f.size/1024/1024).toFixed(1)} MB</span>
                  <button onClick={() => setFiles(prev => prev.filter((_,j) => j !== i))}
                    style={{ color:'var(--danger)', fontSize:16, lineHeight:1, background:'none', border:'none', cursor:'pointer' }}>
                    ×
                  </button>
                </div>
              ))}
            </div>
          )}
        </div>
      </Modal>

      <ConfirmModal
        open={!!deleteModal} onClose={() => setDeleteModal(null)}
        title="Delete Folder"
        message={`Delete folder "${deleteModal?.folder_name}" and all ${deleteModal?.file_count} file(s)?`}
        loading={deleteMut.isPending}
        onConfirm={() => deleteMut.mutate(deleteModal.folder_name)}
      />
    </div>
  );
}// src/app/(admin)/production-lines/[id]/page.js
'use client';
import { useState } from 'react';
import { useParams } from 'next/navigation';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { getLine, updateLine, updateLineDisplays, updateTvOrder, getDisplays, getAssignedDisplays } from '../../../../../lib/api';
import Card from '../../../../../components/ui/Card';
import Badge from '../../../../../components/ui/Badge';
import Button from '../../../../../components/ui/Button';
import Toggle from '../../../../../components/ui/Toggle';
import Modal from '../../../../../components/ui/Modal';
import { Field, Input, Textarea } from '../../../../../components/ui/Input';
import { useToast } from '../../../../../components/ui/Toast';
import { ArrowLeft, ArrowUp, ArrowDown, Edit } from 'lucide-react';
import Link from 'next/link';

export default function LineDetailPage() {
  const { id }   = useParams();
  const toast    = useToast();
  const qc       = useQueryClient();
  const inv      = () => qc.invalidateQueries({ queryKey: ['line', id] });

  const { data }       = useQuery({ queryKey: ['line', id],    queryFn: () => getLine(id) });
  const { data: dData }      = useQuery({ queryKey: ['displays'],          queryFn: getDisplays });
  const { data: assignedData } = useQuery({ queryKey: ['assigned-displays'], queryFn: getAssignedDisplays });
  const line       = data?.line;
  const allDisplays  = dData?.displays || [];
  // Feature 6: map of display_id → line_name for already-assigned displays
  const assignedMap  = {};
  (assignedData?.assigned || []).forEach(a => {
    assignedMap[a.display_id] = a.production_line_name;
  });

  const [editModal, setEditModal] = useState(false);
  const [editForm,  setEditForm]  = useState({ production_line_name:'', description:'' });

  // TV order state — stored locally until saved
  const [tvOrder, setTvOrder] = useState(null);

  const currentOrder = tvOrder || (line?.tv_order ? JSON.parse(line.tv_order).map(String) : []);
  const attachedIds  = allDisplays.filter(d => currentOrder.includes(String(d.id))).map(d => d.id);
  const orderedDisplays = currentOrder
    .map(oid => allDisplays.find(d => String(d.id) === oid))
    .filter(Boolean);

  // Mutations
  const editMut = useMutation({
    mutationFn: (body) => updateLine(id, body),
    onSuccess: () => { inv(); setEditModal(false); toast('Updated!'); },
    onError:   (e) => toast(e.message, 'danger'),
  });

  const toggleMut = useMutation({
    mutationFn: () => updateLine(id, { active_line: !line?.active_line }),
    onSuccess: inv,
    onError:   (e) => toast(e.message, 'danger'),
  });

  const displaysMut = useMutation({
    mutationFn: (ids) => updateLineDisplays(id, { display_ids: ids }),
    onSuccess: inv,
    onError:   (e) => toast(e.message, 'danger'),
  });

  const orderMut = useMutation({
    mutationFn: (order) => updateTvOrder(id, { tv_order: order }),
    onSuccess: () => { inv(); setTvOrder(null); toast('TV download order saved!'); },
    onError:   (e) => toast(e.message, 'danger'),
  });

  const toggleDisplay = (dId) => {
    const strId = String(dId);
    const newOrder = currentOrder.includes(strId)
      ? currentOrder.filter(x => x !== strId)
      : [...currentOrder, strId];
    setTvOrder(newOrder);
    displaysMut.mutate(newOrder.map(Number));
  };

  const moveUp   = (idx) => { const o=[...currentOrder]; [o[idx-1],o[idx]]=[o[idx],o[idx-1]]; setTvOrder(o); };
  const moveDown = (idx) => { const o=[...currentOrder]; [o[idx+1],o[idx]]=[o[idx],o[idx+1]]; setTvOrder(o); };

  if (!line) return <div style={{ padding:40, textAlign:'center' }}><div className="spinner spinner--lg" style={{ margin:'0 auto' }} /></div>;

  return (
    <div>
      <div className="page-header">
        <div style={{ display:'flex', alignItems:'center', gap:12 }}>
          <Link href="/admin/production-lines">
            <Button variant="ghost" size="sm"><ArrowLeft size={16} /></Button>
          </Link>
          <div>
            <h2>{line.production_line_name}</h2>
            <p style={{ marginTop:2 }}>{line.description || 'No description'}</p>
          </div>
        </div>
        <div style={{ display:'flex', gap:10, alignItems:'center' }}>
          <Button variant="secondary" size="sm" onClick={() => { setEditForm({ production_line_name:line.production_line_name, description:line.description||'' }); setEditModal(true); }}>
            <Edit size={14} /> Edit
          </Button>
          <Toggle checked={!!line.active_line} onChange={() => toggleMut.mutate()} label="Active" />
        </div>
      </div>

      <div className="two-col" style={{ marginBottom:20 }}>
        {/* TV order panel */}
        <Card title="Download Order" subtitle="TVs download content in this sequence — first TV starts immediately">
          <div style={{ display:'flex', flexDirection:'column', gap:8, marginBottom:16 }}>
            {orderedDisplays.length === 0 && (
              <div className="empty"><div className="empty__title">No displays attached</div><p>Add displays below</p></div>
            )}
            {orderedDisplays.map((d, idx) => (
              <div key={d.id} style={{ display:'flex', alignItems:'center', gap:10, padding:'10px 14px', background:'var(--bg-main)', borderRadius:'var(--radius-sm)', border:'1px solid var(--border)' }}>
                <div style={{ width:24, height:24, borderRadius:'50%', background:'var(--primary)', color:'white', display:'flex', alignItems:'center', justifyContent:'center', fontSize:12, fontWeight:700, flexShrink:0 }}>
                  {idx + 1}
                </div>
                <div style={{ flex:1 }}>
                  <div style={{ fontWeight:600, fontSize:13 }}>{d.display_name}</div>
                  <code style={{ fontSize:11, color:'var(--text-muted)' }}>{d.display_number}</code>
                </div>
                <Badge variant={d.status==='ONLINE' ? 'success' : 'danger'}>{d.status}</Badge>
                <div style={{ display:'flex', flexDirection:'column', gap:2 }}>
                  <button disabled={idx === 0} onClick={() => moveUp(idx)}
                    style={{ padding:'2px 4px', border:'1px solid var(--border)', borderRadius:4, cursor:'pointer', background:'white', opacity: idx===0 ? .4 : 1 }}>
                    <ArrowUp size={12} />
                  </button>
                  <button disabled={idx === orderedDisplays.length-1} onClick={() => moveDown(idx)}
                    style={{ padding:'2px 4px', border:'1px solid var(--border)', borderRadius:4, cursor:'pointer', background:'white', opacity: idx===orderedDisplays.length-1 ? .4 : 1 }}>
                    <ArrowDown size={12} />
                  </button>
                </div>
              </div>
            ))}
          </div>
          {tvOrder && (
            <Button variant="primary" size="sm" loading={orderMut.isPending} onClick={() => orderMut.mutate(tvOrder)}>
              Save Order
            </Button>
          )}
        </Card>

        {/* Attach/detach displays */}
        <Card title="Displays" subtitle="Toggle to attach or detach from this line">
          <div style={{ display:'flex', flexDirection:'column', gap:8 }}>
            {allDisplays.map(d => {
              const attached    = attachedIds.includes(d.id);
              // A display is locked if it's assigned to a DIFFERENT line (not this one)
              const otherLine   = assignedMap[d.display_id || d.id];
              const lockedLine  = otherLine && !attached ? otherLine : null;

              return (
                <div key={d.id}
                  onClick={() => !lockedLine && toggleDisplay(d.id)}
                  title={lockedLine ? `Already assigned to "${lockedLine}"` : ''}
                  style={{
                    display:'flex', alignItems:'center', gap:12, padding:'10px 14px',
                    borderRadius:'var(--radius-sm)',
                    cursor: lockedLine ? 'not-allowed' : 'pointer',
                    border:`1.5px solid ${attached ? 'var(--primary)' : lockedLine ? 'var(--border)' : 'var(--border)'}`,
                    background: attached ? 'var(--primary-10)' : lockedLine ? 'var(--bg-main)' : 'white',
                    opacity: lockedLine ? 0.55 : 1,
                    transition:'all .18s',
                  }}>
                  <div style={{ width:10,height:10,borderRadius:'50%',background:d.status==='ONLINE'?'var(--success)':'var(--danger)',flexShrink:0 }} />
                  <div style={{ flex:1 }}>
                    <div style={{ fontWeight:600, fontSize:13, color: lockedLine ? 'var(--text-muted)' : 'var(--text-heading)' }}>
                      {d.display_name}
                    </div>
                    <code style={{ fontSize:11, color:'var(--text-muted)' }}>{d.display_number}</code>
                    {lockedLine && (
                      <div style={{ fontSize:11, color:'var(--warning)', marginTop:2 }}>
                        🔒 Assigned to "{lockedLine}"
                      </div>
                    )}
                  </div>
                  {attached && <span style={{ fontSize:12, color:'var(--primary)', fontWeight:700 }}>✓</span>}
                </div>
              );
            })}
            {allDisplays.length === 0 && <div className="empty"><div className="empty__title">No displays available</div></div>}
          </div>
        </Card>
      </div>

      {/* Edit modal */}
      <Modal open={editModal} onClose={() => setEditModal(false)} title="Edit Production Line"
        footer={<>
          <Button variant="secondary" onClick={() => setEditModal(false)}>Cancel</Button>
          <Button variant="primary" loading={editMut.isPending} onClick={() => editMut.mutate(editForm)}>
            Save Changes
          </Button>
        </>}>
        <div className="form-grid">
          <Field label="Line Name *">
            <Input value={editForm.production_line_name}
              onChange={e => setEditForm(f => ({...f, production_line_name: e.target.value}))} />
          </Field>
          <Field label="Description">
            <Textarea value={editForm.description}
              onChange={e => setEditForm(f => ({...f, description: e.target.value}))} />
          </Field>
        </div>
      </Modal>
    </div>
  );
}
// src/app/(admin)/production-lines/page.js
'use client';
import { useState } from 'react';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { getLines, createLine, deleteLine, toggleActiveLine, getDisplays } from '../../../../lib/api';
import Card from '../../../../components/ui/Card';
import Badge from '../../../../components/ui/Badge';
import Button from '../../../../components/ui/Button';
import Modal from '../../../../components/ui/Modal';
import ConfirmModal from '../../../../components/ui/ConfirmModal';
import Toggle from '../../../../components/ui/Toggle';
import { Field, Input, Textarea } from '../../../../components/ui/Input';
import { useToast } from '../../../../components/ui/Toast';
import { Plus, Trash2, GitBranch } from 'lucide-react';
import Link from 'next/link';

export default function ProductionLinesPage() {
  const toast = useToast();
  const qc = useQueryClient();
  const { data, isLoading } = useQuery({ queryKey: ['lines'], queryFn: getLines });
  const { data: displayData } = useQuery({ queryKey: ['displays'], queryFn: getDisplays });
  const lines = data?.lines || [];
  const displays = displayData?.displays || [];

  const [createModal, setCreateModal] = useState(false);
  const [deleteModal, setDeleteModal] = useState(null);
  const [selectedDisplays, setSelectedDisplays] = useState([]);
  const [form, setForm] = useState({ production_line_name: '', description: '' });

  const createMut = useMutation({
    mutationFn: (data) => createLine(data),
    onSuccess: () => { qc.invalidateQueries({ queryKey: ['lines'] }); setCreateModal(false); setForm({production_line_name:'',description:''}); setSelectedDisplays([]); toast('Production line created!'); },
    onError: (e) => toast(e.message, 'danger'),
  });

  const deleteMut = useMutation({
    mutationFn: (id) => deleteLine(id),
    onSuccess: () => { qc.invalidateQueries({ queryKey: ['lines'] }); setDeleteModal(null); toast('Line deleted'); },
    onError: (e) => toast(e.message, 'danger'),
  });

  const toggleMut = useMutation({
    mutationFn: (id) => toggleActiveLine(id),
    onSuccess: () => qc.invalidateQueries({ queryKey: ['lines'] }),
    onError: (e) => toast(e.message, 'danger'),
  });

  const toggleDisplay = (id) => {
    setSelectedDisplays(prev => prev.includes(id) ? prev.filter(x => x !== id) : [...prev, id]);
  };

  const handleCreate = () => {
    createMut.mutate({
      ...form,
      display_ids: selectedDisplays,
      tv_order: selectedDisplays.map(String),
    });
  };

  return (
    <div>
      <div className="page-header">
        <div><h2>Production Lines</h2><p>Manage departments and display groups</p></div>
        <Button variant="primary" onClick={() => setCreateModal(true)}><Plus size={16}/>New Line</Button>
      </div>

      <div style={{display:'flex',flexDirection:'column',gap:12}}>
        {isLoading && [...Array(3)].map((_,i) => <div key={i} className="skeleton" style={{height:90,borderRadius:'var(--radius-lg)'}} />)}
        {lines.map(line => (
          <Card key={line.id} flat>
            <div style={{display:'flex',alignItems:'center',gap:16}}>
              <div style={{width:44,height:44,borderRadius:'var(--radius-md)',background:'var(--primary-10)',display:'flex',alignItems:'center',justifyContent:'center',flexShrink:0}}>
                <GitBranch size={20} color="var(--primary)" />
              </div>
              <div style={{flex:1}}>
                <div style={{fontWeight:700,fontSize:15,color:'var(--text-heading)'}}>{line.production_line_name}</div>
                <div style={{fontSize:13,color:'var(--text-muted)',marginTop:2}}>{line.description || 'No description'}</div>
                {line.display_numbers && <div style={{fontSize:12,color:'var(--text-muted)',marginTop:4}}>TVs: {line.display_numbers}</div>}
              </div>
              <div style={{display:'flex',alignItems:'center',gap:12}}>
                <Toggle checked={!!line.active_line} onChange={() => toggleMut.mutate(line.id)} label="Active" />
                <Link href={`/admin/production-lines/${line.id}`}>
                  <Button variant="secondary" size="sm">Manage</Button>
                </Link>
                <Button variant="ghost" size="sm" onClick={() => setDeleteModal(line)}>
                  <Trash2 size={14} color="var(--danger)" />
                </Button>
              </div>
            </div>
          </Card>
        ))}
        {!isLoading && lines.length === 0 && (
          <Card>
            <div className="empty"><div className="empty__icon">🏭</div><div className="empty__title">No production lines yet</div></div>
          </Card>
        )}
      </div>

      <Modal open={createModal} onClose={() => setCreateModal(false)} title="Create Production Line"
        footer={<>
          <Button variant="secondary" onClick={() => setCreateModal(false)}>Cancel</Button>
          <Button variant="primary" loading={createMut.isPending} onClick={handleCreate}>Create</Button>
        </>}>
        <div className="form-grid">
          <Field label="Line Name *">
            <Input placeholder="e.g. Assembly Line A" value={form.production_line_name} onChange={e => setForm(f => ({...f, production_line_name: e.target.value}))} />
          </Field>
          <Field label="Description">
            <Textarea placeholder="Optional description" value={form.description} onChange={e => setForm(f => ({...f, description: e.target.value}))} />
          </Field>
          <Field label="Attach Displays" hint="Select TVs to include in this line">
            <div style={{display:'flex',flexDirection:'column',gap:8,maxHeight:200,overflowY:'auto',padding:4}}>
              {displays.map(d => (
                <label key={d.id} style={{display:'flex',alignItems:'center',gap:10,cursor:'pointer',padding:'8px 12px',background:selectedDisplays.includes(d.id)?'var(--primary-10)':'var(--bg-main)',borderRadius:'var(--radius-sm)',border:`1px solid ${selectedDisplays.includes(d.id)?'var(--primary)':'transparent'}`}}>
                  <input type="checkbox" checked={selectedDisplays.includes(d.id)} onChange={() => toggleDisplay(d.id)} />
                  <span style={{fontSize:13,fontWeight:500}}>{d.display_name}</span>
                  <code style={{fontSize:11,marginLeft:'auto',color:'var(--text-muted)'}}>{d.display_number}</code>
                  <Badge variant={d.status==='ONLINE'?'success':'danger'}>{d.status}</Badge>
                </label>
              ))}
              {displays.length === 0 && <p style={{fontSize:13,color:'var(--text-muted)',textAlign:'center',padding:12}}>No displays available</p>}
            </div>
          </Field>
        </div>
      </Modal>

      <ConfirmModal
        open={!!deleteModal} onClose={() => setDeleteModal(null)}
        title="Delete Production Line"
        message={`Delete "${deleteModal?.production_line_name}"? All associated content will be removed.`}
        loading={deleteMut.isPending}
        onConfirm={() => deleteMut.mutate(deleteModal.id)}
      />
    </div>
  );
}
// src/app/(admin)/admin/profile/page.js
'use client';
import { useState, useRef } from 'react';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { getProfile, updateProfile, uploadOwnLogo } from '../../../../lib/api';
import { useToast } from '../../../../components/ui/Toast';
import Card from '../../../../components/ui/Card';
import Button from '../../../../components/ui/Button';
import { Field, Input } from '../../../../components/ui/Input';
import { Camera, Building, Mail, Phone, Save } from 'lucide-react';

const BASE_URL = process.env.NEXT_PUBLIC_API_URL || 'http://localhost:5004';

export default function ProfilePage() {
  const toast = useToast();
  const qc    = useQueryClient();
  const fileRef = useRef();

  const { data, isLoading } = useQuery({ queryKey:['profile'], queryFn: getProfile });
  const client = data?.client;

  const [form, setForm] = useState({ admin_email:'', contact_phone:'' });
  const [logoUploading, setLogoUploading] = useState(false);
  const [preview, setPreview] = useState(null);

  // Populate form when data loads
  useState(() => {
    if (client) {
      setForm({ admin_email: client.admin_email||'', contact_phone: client.contact_phone||'' });
    }
  }, [client]);

  const updateMut = useMutation({
    mutationFn: () => updateProfile(form),
    onSuccess: () => { qc.invalidateQueries({ queryKey:['profile'] }); toast('Profile updated!'); },
    onError:   (e) => toast(e.message, 'danger'),
  });

  const handleLogoChange = async (e) => {
    const file = e.target.files?.[0];
    if (!file) return;
    // Show preview
    const url = URL.createObjectURL(file);
    setPreview(url);
    setLogoUploading(true);
    try {
      await uploadOwnLogo(file);
      qc.invalidateQueries({ queryKey:['profile'] });
      qc.invalidateQueries({ queryKey:['profile', undefined] });
      toast('Logo updated! Refresh to see in sidebar.');
    } catch (e) {
      toast(e.message, 'danger');
    } finally {
      setLogoUploading(false);
    }
  };

const logoUrl = preview
  || (client?.company_logo ? `/api/logo?path=${encodeURIComponent(client.company_logo)}` : null);

  return (
    <div>
      <div className="page-header">
        <div><h2>Company Profile</h2><p>Update your company information and logo</p></div>
      </div>

      <div className="two-col">
        {/* Logo card */}
        <Card title="Company Logo" subtitle="Shown in sidebar for all your users">
          <div style={{ display:'flex', flexDirection:'column', alignItems:'center', gap:20, padding:'20px 0' }}>
            {/* Logo preview */}
            <div
              onClick={() => fileRef.current?.click()}
              style={{
                width:160, height:160, borderRadius:'var(--radius-lg)',
                border:'2px dashed var(--border)', cursor:'pointer',
                display:'flex', alignItems:'center', justifyContent:'center',
                background:'var(--bg-main)', overflow:'hidden', position:'relative',
                transition:'border-color .18s',
              }}
              onMouseEnter={e => e.currentTarget.style.borderColor='var(--primary)'}
              onMouseLeave={e => e.currentTarget.style.borderColor='var(--border)'}
            >
              {logoUrl ? (
                <>
                  <img src={logoUrl} alt="Company logo" style={{ width:'100%', height:'100%', objectFit:'contain', padding:12 }} />
                  <div style={{ position:'absolute', inset:0, background:'rgba(0,0,0,.4)', display:'flex', alignItems:'center', justifyContent:'center', opacity:0, transition:'.18s' }}
                    onMouseEnter={e => e.currentTarget.style.opacity=1}
                    onMouseLeave={e => e.currentTarget.style.opacity=0}
                  >
                    <Camera size={28} color="white" />
                  </div>
                </>
              ) : (
                <div style={{ textAlign:'center', color:'var(--text-muted)' }}>
                  {logoUploading ? (
                    <div className="spinner" style={{ margin:'0 auto 8px' }} />
                  ) : (
                    <Camera size={32} style={{ margin:'0 auto 8px', opacity:.4 }} />
                  )}
              // NEW
<div style={{ fontSize:13 }}>Click to upload logo</div>
<div style={{ fontSize:11, marginTop:4, color:'var(--warning)', fontWeight:500 }}>
  ⚠️ Recommended: 200×56px, PNG with transparent background
</div>
<div style={{ fontSize:11, marginTop:2 }}>Max 5MB — wide logos work best</div>
                </div>
              )}
            </div>

            <input ref={fileRef} type="file" accept="image/*" style={{ display:'none' }} onChange={handleLogoChange} />

            <Button variant="secondary" onClick={() => fileRef.current?.click()} loading={logoUploading}>
              <Camera size={14} /> {logoUrl ? 'Change Logo' : 'Upload Logo'}
            </Button>

            {client?.company_name && (
              <div style={{ fontSize:13, color:'var(--text-muted)', textAlign:'center' }}>
                If no logo, your company initial <strong>{client.company_name.charAt(0).toUpperCase()}</strong> is shown
              </div>
            )}
          </div>
        </Card>

        {/* Profile info card */}
        <Card title="Company Information">
          <div className="form-grid" style={{ marginTop:8 }}>
            <Field label="Company Name">
              <div style={{ display:'flex', alignItems:'center', gap:10, padding:'10px 14px', background:'var(--bg-main)', borderRadius:'var(--radius-sm)', fontSize:14 }}>
                <Building size={16} color="var(--text-muted)" />
                <span style={{ color:'var(--text-body)' }}>{client?.company_name || '—'}</span>
                <span style={{ marginLeft:'auto', fontSize:11, color:'var(--text-muted)' }}>Cannot change</span>
              </div>
            </Field>

            <Field label="Admin Username">
              <div style={{ display:'flex', alignItems:'center', gap:10, padding:'10px 14px', background:'var(--bg-main)', borderRadius:'var(--radius-sm)', fontSize:14 }}>
                <span style={{ color:'var(--text-body)' }}>{client?.admin_username || '—'}</span>
                <span style={{ marginLeft:'auto', fontSize:11, color:'var(--text-muted)' }}>Cannot change</span>
              </div>
            </Field>

            <Field label="Admin Email">
              <div style={{ position:'relative' }}>
                <Mail size={15} style={{ position:'absolute', left:14, top:'50%', transform:'translateY(-50%)', color:'var(--text-muted)', pointerEvents:'none' }} />
                <Input
                  type="email"
                  placeholder="admin@company.com"
                  value={form.admin_email}
                  onChange={e => setForm(f => ({...f, admin_email: e.target.value}))}
                  style={{ paddingLeft:40 }}
                />
              </div>
            </Field>

            <Field label="Contact Phone">
              <div style={{ position:'relative' }}>
                <Phone size={15} style={{ position:'absolute', left:14, top:'50%', transform:'translateY(-50%)', color:'var(--text-muted)', pointerEvents:'none' }} />
                <Input
                  placeholder="+91 98765 43210"
                  value={form.contact_phone}
                  onChange={e => setForm(f => ({...f, contact_phone: e.target.value}))}
                  style={{ paddingLeft:40 }}
                />
              </div>
            </Field>

            <Button
              variant="primary"
              loading={updateMut.isPending}
              onClick={() => updateMut.mutate()}
              style={{ marginTop:8 }}
            >
              <Save size={15} /> Save Changes
            </Button>
          </div>
        </Card>
      </div>
    </div>
  );
}
// loading.js — skeleton shown while page data loads
export default function Loading() {
  return (
    <div>
      <div style={{display:'flex',justifyContent:'space-between',alignItems:'center',marginBottom:24}}>
        <div><div className="skeleton" style={{width:200,height:28,marginBottom:8}} /><div className="skeleton" style={{width:140,height:16}} /></div>
        <div className="skeleton" style={{width:120,height:40}} />
      </div>
      <div style={{display:'grid',gridTemplateColumns:'repeat(auto-fit,minmax(200px,1fr))',gap:16,marginBottom:24}}>
        {[...Array(4)].map((_,i)=><div key={i} className="skeleton" style={{height:100,borderRadius:20}} />)}
      </div>
      <div className="skeleton" style={{height:300,borderRadius:20}} />
    </div>
  );
}
// src/app/(admin)/admin/users/page.js
'use client';
import { useState } from 'react';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import {
  getUsers, createUser, updateUser, deleteUser,
  toggleUserStatus, changeUserPassword, getDisplays, getLines,
} from '../../../../lib/api';
import { fmt } from '../../../../lib/utils';
import { useAuth } from '../../../../lib/auth';
import Card from '../../../../components/ui/Card';
import Badge from '../../../../components/ui/Badge';
import Button from '../../../../components/ui/Button';
import Modal from '../../../../components/ui/Modal';
import ConfirmModal from '../../../../components/ui/ConfirmModal';
import Toggle from '../../../../components/ui/Toggle';
import { Field, Input, Select } from '../../../../components/ui/Input';
import { useToast } from '../../../../components/ui/Toast';
import Avatar from '../../../../components/ui/Avatar';
import { Plus, Trash2, Edit, Key, Search } from 'lucide-react';
import Pagination from '../../../../components/ui/Pagination';

export default function UsersPage() {
  const toast    = useToast();
  const qc       = useQueryClient();
  const { user } = useAuth();
  const inv      = () => qc.invalidateQueries({ queryKey: ['users'] });

  const { data, isLoading } = useQuery({ queryKey: ['users'],    queryFn: getUsers });
  const { data: dispData }  = useQuery({ queryKey: ['displays'], queryFn: getDisplays });
  const { data: lineData }  = useQuery({ queryKey: ['lines'],    queryFn: getLines });
  const users    = data?.users        || [];
  const displays = dispData?.displays || [];
  const lines    = lineData?.lines    || [];

  const [search,      setSearch]      = useState('');

  const [_page, _setPage] = useState(1);
  const PAGE_SIZE = 15;
  const [userType,    setUserType]    = useState('all'); // 'all' | 'employee' | 'display'
  const [createModal, setCreateModal] = useState(false);
  const [editModal,   setEditModal]   = useState(null);
  const [pwModal,     setPwModal]     = useState(null);
  const [deleteModal, setDeleteModal] = useState(null);

  // ── Form state at TOP LEVEL — no cursor jump ──
  const blank = { username:'', email:'', password:'', production_line_id:'', assigned_display_id:'', has_delete_permission:false };
  const [form,  setForm]  = useState(blank);
  const [newPw, setNewPw] = useState('');

  // Stable setters
  const setUsername   = e => setForm(f => ({ ...f, username:            e.target.value }));
  const setEmail      = e => setForm(f => ({ ...f, email:               e.target.value }));
  const setPassword   = e => setForm(f => ({ ...f, password:            e.target.value }));
  const setLineId     = e => setForm(f => ({ ...f, production_line_id:  e.target.value }));
  const setDisplayId  = e => setForm(f => ({ ...f, assigned_display_id: e.target.value }));
  const setDeletePerm = v => setForm(f => ({ ...f, has_delete_permission: v }));

  const createMut = useMutation({
    mutationFn: createUser,
    onSuccess: () => { inv(); setCreateModal(false); setForm(blank); toast('User created!'); },
    onError:   (e) => toast(e.message, 'danger'),
  });

  const editMut = useMutation({
    mutationFn: ({ id, body }) => updateUser(id, body),
    onSuccess: () => { inv(); setEditModal(null); toast('User updated!'); },
    onError:   (e) => toast(e.message, 'danger'),
  });

  const pwMut = useMutation({
    mutationFn: ({ id, pw }) => changeUserPassword(id, { new_password: pw }),
    onSuccess: () => { setPwModal(null); setNewPw(''); toast('Password changed!'); },
    onError:   (e) => toast(e.message, 'danger'),
  });

  const deleteMut = useMutation({
    mutationFn: (id) => deleteUser(id),
    onSuccess: () => { inv(); setDeleteModal(null); toast('User deleted'); },
    onError:   (e) => toast(e.message, 'danger'),
  });

  const toggleMut = useMutation({
    mutationFn: (id) => toggleUserStatus(id),
    onSuccess: inv,
    onError:   (e) => toast(e.message, 'danger'),
  });

  const openEdit = (u) => {
    setForm({
      username:            u.username,
      email:               u.email || '',
      password:            '',
      production_line_id:  u.production_line_id  || '',
      assigned_display_id: u.assigned_display_id || '',
      has_delete_permission: !!u.has_delete_permission,
    });
    setEditModal(u);
  };

  const filtered = users.filter(u => {
    const isDisplay  = u.username?.startsWith('display_');
    const matchType  = userType === 'all' ||
                      (userType === 'display'  && isDisplay) ||
                      (userType === 'employee' && !isDisplay);
    const matchSearch = !search ||
      u.username?.toLowerCase().includes(search.toLowerCase()) ||
      u.email?.toLowerCase().includes(search.toLowerCase()) ||
      u.production_line_name?.toLowerCase().includes(search.toLowerCase()) ||
      u.display_number?.toLowerCase().includes(search.toLowerCase());
    return matchType && matchSearch;
  });

  // Determine if current logged-in user is admin viewing their own entry
  const isAdminUser = (u) => u.id === user?.id && user?.role === 'CLIENT_ADMIN';

  // Form fields — inlined directly, no sub-component
  const formFields = (mode) => (
    <div className="form-grid">
      <Field label="Username *">
        <Input
          placeholder="e.g. john_operator"
          value={form.username}
          onChange={setUsername}
          disabled={mode === 'edit'}
        />
      </Field>

      {/* Email field — new */}
      <Field label="Email" hint="Optional — used for notifications">
        <Input
          type="email"
          placeholder="e.g. john@company.com"
          value={form.email}
          onChange={setEmail}
        />
      </Field>

      {mode === 'create' && (
        <Field label="Password *" hint="Min 8 characters">
          <Input
            type="password"
            placeholder="Enter password"
            value={form.password}
            onChange={setPassword}
          />
        </Field>
      )}
      <Field label="Assign to Production Line">
        <Select value={form.production_line_id} onChange={setLineId}>
          <option value="">— None —</option>
          {lines.map(l => <option key={l.id} value={l.id}>{l.production_line_name}</option>)}
        </Select>
      </Field>
      <Field label="Assign to Display">
        <Select value={form.assigned_display_id} onChange={setDisplayId}>
          <option value="">— None —</option>
          {displays.map(d => <option key={d.id} value={d.id}>{d.display_name} ({d.display_number})</option>)}
        </Select>
      </Field>
      <Toggle
        checked={form.has_delete_permission}
        onChange={setDeletePerm}
        label="Allow delete permission"
      />
    </div>
  );

  // ── Pagination ────────────────────────────────────────────
  const _total      = (filtered || []).length;
  const _totalPages = Math.ceil(_total / PAGE_SIZE);
  const _paged      = (filtered || []).slice((_page - 1) * PAGE_SIZE, _page * PAGE_SIZE);

  return (
    <div>
      <div className="page-header">
        <div><h2>Users</h2><p>Manage employee accounts and display assignments</p></div>
        <Button variant="primary" onClick={() => { setForm(blank); setCreateModal(true); }}>
          <Plus size={16}/> Add User
        </Button>
      </div>

      <Card>
        <div style={{ display:'flex', gap:12, marginBottom:20, alignItems:'center' }}>
          {/* Type filter tabs */}
          {['all','employee','display'].map(t => (
            <button key={t} onClick={() => setUserType(t)}
              style={{ padding:'6px 14px', borderRadius:99, border:'1px solid var(--border)',
                background: userType===t ? 'var(--primary)' : 'white',
                color: userType===t ? 'white' : 'var(--text-body)',
                cursor:'pointer', fontSize:13, fontWeight:600, textTransform:'capitalize' }}>
              {t === 'all' ? 'All Users' : t === 'employee' ? '👤 Employees' : '📺 Displays'}
            </button>
          ))}
        <div style={{ flex:1, position:'relative' }}>
            <Search size={16} style={{ position:'absolute', left:12, top:'50%', transform:'translateY(-50%)', color:'var(--text-muted)' }}/>
            <input className="input" style={{ paddingLeft:38 }}
              placeholder="Search by username, email, line, display…"
              value={search} onChange={e => setSearch(e.target.value)}/>
          </div>
          <Badge variant="primary">{filtered.length} users</Badge>
        </div>

        <div className="table-wrap">
          <table className="table">
            <thead>
              <tr><th>User</th><th>Email</th><th>Role</th><th>Production Line</th><th>Display</th><th>Del Perm</th><th>Status</th><th>Actions</th></tr>
            </thead>
            <tbody>
              {isLoading && [...Array(3)].map((_,i) => (
                <tr key={i}><td colSpan={8}><div className="skeleton" style={{ height:20 }}/></td></tr>
              ))}
              {_paged.map(u => {
                const isAdmin = isAdminUser(u);
                return (
                  <tr key={u.id} style={{ background: isAdmin ? 'var(--primary-10)' : undefined }}>
                    <td>
                      <div style={{ display:'flex', alignItems:'center', gap:10 }}>
                        <Avatar name={u.username} size="sm"/>
                        <div>
                          <div className="table__name">
                            {u.username}
                            {isAdmin && <span style={{ marginLeft:6, fontSize:11, background:'var(--primary)', color:'white', padding:'1px 6px', borderRadius:99, fontWeight:600 }}>YOU</span>}
                          </div>
                        </div>
                      </div>
                    </td>
                    <td style={{ fontSize:12, color:'var(--text-muted)' }}>{u.email || '—'}</td>
                    <td>
                      {isAdmin
                        ? <Badge variant="primary">Admin</Badge>
                        : u.username?.startsWith('display_')
                          ? <Badge variant="info">Display</Badge>
                          : <Badge variant="muted">Employee</Badge>
                      }
                    </td>
                    <td style={{ fontSize:13 }}>{u.production_line_name || '—'}</td>
                    <td>{u.display_number ? <code style={{ fontSize:12 }}>{u.display_number}</code> : '—'}</td>
                    <td>
                      {isAdmin
                        ? <Badge variant="success">All ✓</Badge>
                        : <Badge variant={u.has_delete_permission?'warning':'muted'}>{u.has_delete_permission?'Yes':'No'}</Badge>
                      }
                    </td>
                    <td><Badge variant={u.is_active?'success':'danger'} dot>{u.is_active?'Active':'Inactive'}</Badge></td>
                    <td>
                      {isAdmin ? (
                        <span style={{ fontSize:12, color:'var(--text-muted)' }}>Admin account</span>
                      ) : (
                        <div style={{ display:'flex', gap:6 }}>
                          <Button variant="ghost" size="sm" onClick={() => openEdit(u)}><Edit size={14}/></Button>
                          <Button variant="ghost" size="sm" onClick={() => { setPwModal(u); setNewPw(''); }}><Key size={14}/></Button>
                          <Button variant="ghost" size="sm" loading={toggleMut.isPending} onClick={() => toggleMut.mutate(u.id)}>
                            <span style={{ fontSize:11, fontWeight:700, color:u.is_active?'var(--warning)':'var(--success)' }}>
                              {u.is_active?'OFF':'ON'}
                            </span>
                          </Button>
                          <Button variant="ghost" size="sm" onClick={() => setDeleteModal(u)}><Trash2 size={14} color="var(--danger)"/></Button>
                        </div>
                      )}
                    </td>
                  </tr>
                );
              })}
              {!isLoading && filtered.length === 0 && (
                <tr><td colSpan={8}>
                  <div className="empty">
                    <div className="empty__icon">👥</div>
                    <div className="empty__title">{search ? 'No users match' : 'No users yet'}</div>
                  </div>
                </td></tr>
              )}
            </tbody>
          </table>
        </div>
        <Pagination page={_page} totalPages={_totalPages} total={_total} pageSize={PAGE_SIZE} onPage={p => _setPage(p)} />
      </Card>

      {/* Create modal */}
      <Modal open={createModal} onClose={() => setCreateModal(false)} title="Add New User"
        footer={<>
          <Button variant="secondary" onClick={() => setCreateModal(false)}>Cancel</Button>
          <Button variant="primary" loading={createMut.isPending} onClick={() => createMut.mutate({
            username:            form.username,
            email:               form.email || undefined,
            password:            form.password,
            production_line_id:  form.production_line_id  ? Number(form.production_line_id)  : undefined,
            assigned_display_id: form.assigned_display_id ? Number(form.assigned_display_id) : undefined,
            has_delete_permission: form.has_delete_permission,
          })}>Create User</Button>
        </>}>
        {formFields('create')}
      </Modal>

      {/* Edit modal */}
      <Modal open={!!editModal} onClose={() => setEditModal(null)} title={`Edit — ${editModal?.username}`}
        footer={<>
          <Button variant="secondary" onClick={() => setEditModal(null)}>Cancel</Button>
          <Button variant="primary" loading={editMut.isPending} onClick={() => editMut.mutate({
            id: editModal.id,
            body: {
              email:               form.email || null,
              production_line_id:  form.production_line_id  ? Number(form.production_line_id)  : null,
              assigned_display_id: form.assigned_display_id ? Number(form.assigned_display_id) : null,
              has_delete_permission: form.has_delete_permission,
            },
          })}>Save Changes</Button>
        </>}>
        {formFields('edit')}
      </Modal>

      {/* Change password modal */}
      <Modal open={!!pwModal} onClose={() => setPwModal(null)} title={`Change Password — ${pwModal?.username}`} size="sm"
        footer={<>
          <Button variant="secondary" onClick={() => setPwModal(null)}>Cancel</Button>
          <Button variant="primary" loading={pwMut.isPending} onClick={() => pwMut.mutate({ id: pwModal.id, pw: newPw })}>
            Update Password
          </Button>
        </>}>
        <Field label="New Password" hint="Minimum 8 characters">
          <Input type="password" value={newPw} onChange={e => setNewPw(e.target.value)} placeholder="Enter new password"/>
        </Field>
      </Modal>

      <ConfirmModal open={!!deleteModal} onClose={() => setDeleteModal(null)}
        title="Delete User"
        message={`Permanently delete "${deleteModal?.username}"?`}
        loading={deleteMut.isPending}
        onConfirm={() => deleteMut.mutate(deleteModal.id)}/>
    </div>
  );
}
// src/app/(employee)/layout.js
import Sidebar from '../../components/layout/Sidebar';
import Header  from '../../components/layout/Header';
export default function EmployeeLayout({ children }) {
  return (
    <div className="app-shell">
      <Sidebar />
      <Header />
      <main className="page-main">{children}</main>
    </div>
  );
}
// error.js — per route group error boundary
'use client';
import { useEffect } from 'react';
import Button from '../../components/ui/Button';
export default function ErrorPage({ error, reset }) {
  useEffect(() => { console.error(error); }, [error]);
  return (
    <div style={{display:'flex',flexDirection:'column',alignItems:'center',justifyContent:'center',minHeight:'60vh',textAlign:'center',gap:12}}>
      <div style={{fontSize:48}}>⚠️</div>
      <h2 style={{fontSize:20,fontWeight:700,color:'var(--text-heading)'}}>Something went wrong</h2>
      <p style={{color:'var(--text-muted)',fontSize:14,maxWidth:360}}>{error?.message || 'An unexpected error occurred'}</p>
      <Button variant="primary" onClick={reset}>Try Again</Button>
    </div>
  );
}
'use client';
// src/app/(employee)/employee/assignments/page.js
import { useState, useCallback } from 'react';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import {
  getAssignments, createAssignment, updateAssignment,
  deleteAssignment, getDisplays, getFolders, getFolderFiles, uploadFiles,
} from '../../../../lib/api';
import { fmt } from '../../../../lib/utils';
import { useToast } from '../../../../components/ui/Toast';
import Card         from '../../../../components/ui/Card';
import Badge        from '../../../../components/ui/Badge';
import Button       from '../../../../components/ui/Button';
import Modal        from '../../../../components/ui/Modal';
import ConfirmModal from '../../../../components/ui/ConfirmModal';
import { Field, Input, Select } from '../../../../components/ui/Input';
import { Plus, Trash2, Edit, Upload, X } from 'lucide-react';
import { useDropzone } from 'react-dropzone';
import Pagination from '../../../../components/ui/Pagination';

const TABS = ['From Library', 'Upload New'];

export default function EmployeeAssignments() {
  const toast = useToast();
  const qc    = useQueryClient();
  const inv   = () => qc.invalidateQueries({ queryKey:['emp-assignments'] });

  const { data: asgData,    isLoading } = useQuery({ queryKey:['emp-assignments'], queryFn: getAssignments });
  const { data: displayData }           = useQuery({ queryKey:['emp-displays'],    queryFn: getDisplays });
  const { data: foldersData }           = useQuery({ queryKey:['emp-folders'],     queryFn: getFolders });

  const assignments = asgData?.assignments  || [];
  const displays    = displayData?.displays || [];
  const folders     = foldersData?.folders  || [];

  const [createModal, setCreateModal] = useState(false);

  const [_page, _setPage] = useState(1);
  const PAGE_SIZE = 15;
  const [editModal,   setEditModal]   = useState(null);
  const [delModal,    setDelModal]    = useState(null);
  const [tab,         setTab]         = useState('From Library');

  // Library tab state
  const [selFolder,     setSelFolder]     = useState('');
  const [selectedFiles, setSelectedFiles] = useState([]);
  const [form,          setForm]          = useState({ display_id:'', start_date:'', end_date:'', duration_seconds:10 });

  // Upload tab state
  const [uploadFolder, setUploadFolder] = useState('');
  const [droppedFiles, setDroppedFiles] = useState([]);
  const [uploading,    setUploading]    = useState(false);

  // Edit form
  const [editForm, setEditForm] = useState({ start_date:'', end_date:'', duration_seconds:10 });

  const { data: folderFilesData } = useQuery({
    queryKey: ['emp-asg-files', selFolder],
    queryFn:  () => getFolderFiles(selFolder),
    enabled:  !!selFolder,
  });
  const folderFiles = folderFilesData?.files || [];

  const onDrop = useCallback(accepted => setDroppedFiles(prev => [...prev, ...accepted]), []);
  const { getRootProps, getInputProps, isDragActive } = useDropzone({ onDrop });

  const toggleFile = (id) =>
    setSelectedFiles(prev => prev.includes(id) ? prev.filter(x => x !== id) : [...prev, id]);

  const createMut = useMutation({
    mutationFn: (payload) => createAssignment(payload),
    onSuccess: () => {
      inv(); setCreateModal(false);
      setForm({ display_id:'', start_date:'', end_date:'', duration_seconds:10 });
      setSelFolder(''); setSelectedFiles([]); setDroppedFiles([]);
      toast('Assignment created!');
    },
    onError: (e) => toast(typeof e === 'string' ? e : e.message, 'danger'),
  });

  const editMut = useMutation({
    mutationFn: ({ id, body }) => updateAssignment(id, body),
    onSuccess: () => { inv(); setEditModal(null); toast('Updated!'); },
    onError:   (e) => toast(typeof e === 'string' ? e : e.message, 'danger'),
  });

  const delMut = useMutation({
    mutationFn: deleteAssignment,
    onSuccess: () => { inv(); setDelModal(null); toast('Deleted'); },
    onError:   (e) => toast(typeof e === 'string' ? e : e.message, 'danger'),
  });

  const handleCreate = async () => {
    if (!form.display_id) return toast('Select a display', 'warning');

    if (tab === 'From Library') {
      if (!selFolder)             return toast('Select a folder', 'warning');
      if (!selectedFiles.length)  return toast('Select at least one file', 'warning');
      for (const fileId of selectedFiles) {
        await createMut.mutateAsync({
          media_bucket_id:  Number(fileId),
          display_id:       Number(form.display_id),
          start_date:       form.start_date || new Date().toISOString().slice(0,10),
          end_date:         form.end_date   || '2099-12-31',
          duration_seconds: Number(form.duration_seconds),
        });
      }
    } else {
      if (!uploadFolder.trim())   return toast('Enter a folder name', 'warning');
      if (!droppedFiles.length)   return toast('Select files to upload', 'warning');
      setUploading(true);
      try {
        const res = await uploadFiles(uploadFolder.trim(), droppedFiles);
        qc.invalidateQueries({ queryKey:['emp-folders'] });
        const freshFiles = await getFolderFiles(uploadFolder.trim());
        const uploaded   = (freshFiles.files || []);
        for (const f of uploaded.slice(-droppedFiles.length)) {
          await createMut.mutateAsync({
            media_bucket_id:  Number(f.id),
            display_id:       Number(form.display_id),
            start_date:       form.start_date || new Date().toISOString().slice(0,10),
            end_date:         form.end_date   || '2099-12-31',
            duration_seconds: Number(form.duration_seconds),
          });
        }
      } catch(e) { toast(typeof e === 'string' ? e : e.message, 'danger'); }
      finally { setUploading(false); }
    }
  };

  const openEdit = (a) => {
    setEditForm({
      start_date:       a.start_date ? a.start_date.slice(0,10) : '',
      end_date:         (!a.end_date || a.end_date === '2099-12-31') ? '' : a.end_date.slice(0,10),
      duration_seconds: a.duration_seconds || 10,
    });
    setEditModal(a);
  };

  const resetCreate = () => {
    setCreateModal(false); setTab('From Library');
    setSelFolder(''); setSelectedFiles([]); setDroppedFiles([]);
    setForm({ display_id:'', start_date:'', end_date:'', duration_seconds:10 });
  };

  // ── Pagination ────────────────────────────────────────────
  const _total      = (assignments || []).length;
  const _totalPages = Math.ceil(_total / PAGE_SIZE);
  const _paged      = (assignments || []).slice((_page - 1) * PAGE_SIZE, _page * PAGE_SIZE);

  return (
    <div>
      <div className="page-header">
        <div>
          <h2>Upload Content</h2>
          <p>Assign media files to your displays</p>
        </div>
        <Button variant="primary" onClick={() => { resetCreate(); setCreateModal(true); }}>
          <Plus size={16}/> New Assignment
        </Button>
      </div>

      <Card>
        <div className="table-wrap">
          <table className="table">
            <thead>
              <tr>
                <th>Display</th><th>File</th><th>Start</th><th>End</th>
                <th>Duration</th><th>Status</th><th>Actions</th>
              </tr>
            </thead>
            <tbody>
              {isLoading && [...Array(3)].map((_,i) => (
                <tr key={i}><td colSpan={7}><div className="skeleton" style={{height:20}}/></td></tr>
              ))}
              {_paged.map(a => (
                <tr key={a.id}>
                  <td><div className="table__name">{a.display_name || a.display_number}</div></td>
                  <td style={{fontSize:13}}>{a.file_name}</td>
                  <td style={{fontSize:12}}>{fmt.date(a.start_date)}</td>
                  <td style={{fontSize:12}}>
                    {!a.end_date || a.end_date === '2099-12-31'
                      ? <span style={{color:'var(--success)',fontSize:12}}>No expiry</span>
                      : fmt.date(a.end_date)}
                  </td>
                  <td style={{fontSize:13, fontWeight:600}}>
                    {a.duration_seconds ? `${a.duration_seconds}s` : '—'}
                  </td>
                  <td><Badge variant={a.is_active?'success':'muted'}>{a.is_active?'Active':'Inactive'}</Badge></td>
                  <td>
                    <div style={{display:'flex',gap:6}}>
                      <Button variant="ghost" size="sm" onClick={() => openEdit(a)}><Edit size={13}/></Button>
                      <Button variant="ghost" size="sm" onClick={() => setDelModal(a)}>
                        <Trash2 size={13} color="var(--danger)"/>
                      </Button>
                    </div>
                  </td>
                </tr>
              ))}
              {!isLoading && assignments.length === 0 && (
                <tr><td colSpan={7}>
                  <div className="empty">
                    <div style={{fontSize:40,marginBottom:8}}>📋</div>
                    <div className="empty__title">No assignments yet</div>
                    <p style={{color:'var(--text-muted)',fontSize:13}}>Click "New Assignment" to get started</p>
                  </div>
                </td></tr>
              )}
            </tbody>
          </table>
        </div>
        <Pagination page={_page} totalPages={_totalPages} total={_total} pageSize={PAGE_SIZE} onPage={p => _setPage(p)} />
      </Card>

      {/* ── Create Modal ─────────────────────────────────── */}
      <Modal open={createModal} onClose={resetCreate} title="Create Content Assignment" size="lg"
        footer={<>
          <Button variant="secondary" onClick={resetCreate}>Cancel</Button>
          <Button variant="primary" loading={createMut.isPending || uploading} onClick={handleCreate}>
            {tab === 'From Library'
              ? `Assign ${selectedFiles.length || ''} File${selectedFiles.length!==1?'s':''}`
              : uploading ? 'Uploading...' : 'Upload & Assign'}
          </Button>
        </>}>

        {/* Tabs */}
        <div style={{display:'flex',gap:0,marginBottom:20,border:'1px solid var(--border)',borderRadius:'var(--radius-sm)',overflow:'hidden'}}>
          {TABS.map(t => (
            <button key={t} onClick={() => setTab(t)} style={{
              flex:1, padding:'9px 0', fontSize:13, fontWeight:600, cursor:'pointer', border:'none',
              background: tab===t ? 'var(--primary)' : 'white',
              color: tab===t ? 'white' : 'var(--text-body)',
            }}>{t}</button>
          ))}
        </div>

        {/* Common fields */}
        <div className="form-grid form-grid--2" style={{marginBottom:16}}>
          <Field label="Display *">
            <Select value={form.display_id} onChange={e => setForm(f=>({...f,display_id:e.target.value}))}>
              <option value="">Select display...</option>
              {displays.map(d => <option key={d.id} value={d.id}>{d.display_name} ({d.display_number})</option>)}
            </Select>
          </Field>
          <Field label="Duration (seconds)" hint="How long this shows on screen">
            <Input type="number" min={1} value={form.duration_seconds}
              onChange={e => setForm(f=>({...f,duration_seconds:e.target.value}))}/>
          </Field>
          <Field label="Start Date" hint="Defaults to today">
            <Input type="date" value={form.start_date} onChange={e => setForm(f=>({...f,start_date:e.target.value}))}/>
          </Field>
          <Field label="End Date" hint="Leave empty = no expiry">
            <Input type="date" value={form.end_date} onChange={e => setForm(f=>({...f,end_date:e.target.value}))}/>
          </Field>
        </div>

        {/* FROM LIBRARY TAB */}
        {tab === 'From Library' && (
          <div>
            <Field label="My Folder">
              <Select value={selFolder} onChange={e => { setSelFolder(e.target.value); setSelectedFiles([]); }}>
                <option value="">Select folder...</option>
                {folders.map(f => <option key={f.folder_name} value={f.folder_name}>{f.folder_name}</option>)}
              </Select>
            </Field>
            {selFolder && (
              <div style={{marginTop:12}}>
                <div style={{fontSize:12,fontWeight:600,color:'var(--text-muted)',marginBottom:6,textTransform:'uppercase',letterSpacing:.5}}>
                  Select Files
                  <span style={{fontWeight:400,marginLeft:6,color:'var(--primary)'}}>{selectedFiles.length} selected</span>
                </div>
                <div style={{display:'flex',flexDirection:'column',gap:6,maxHeight:200,overflowY:'auto'}}>
                  {folderFiles.map(f => (
                    <div key={f.id} onClick={() => toggleFile(f.id)}
                      style={{display:'flex',alignItems:'center',gap:10,padding:'9px 12px',
                        borderRadius:'var(--radius-sm)',cursor:'pointer',
                        background: selectedFiles.includes(f.id) ? 'var(--primary-10)' : 'var(--bg-main)',
                        border: `1px solid ${selectedFiles.includes(f.id) ? 'var(--primary)' : 'var(--border)'}`,
                        transition:'all .15s'}}>
                      <input type="checkbox" readOnly checked={selectedFiles.includes(f.id)} style={{accentColor:'var(--primary)'}}/>
                      <span style={{fontSize:13,flex:1}}>{f.file_name}</span>
                      <Badge variant="muted">{f.file_type}</Badge>
                    </div>
                  ))}
                  {folderFiles.length === 0 && <p style={{color:'var(--text-muted)',fontSize:13,textAlign:'center',padding:16}}>No files in this folder</p>}
                </div>
              </div>
            )}
          </div>
        )}

        {/* UPLOAD NEW TAB */}
        {tab === 'Upload New' && (
          <div>
            <Field label="Save to Folder" hint="Files will be saved here for future use">
              <Input placeholder="e.g. promo-june" value={uploadFolder}
                onChange={e => setUploadFolder(e.target.value)}/>
            </Field>
            <div {...getRootProps()} style={{
              border:`2px dashed ${isDragActive?'var(--primary)':'var(--border)'}`,
              borderRadius:'var(--radius-md)', padding:24, textAlign:'center', cursor:'pointer',
              background: isDragActive ? 'var(--primary-10)' : 'var(--bg-main)', marginTop:8, transition:'all .18s'}}>
              <input {...getInputProps()}/>
              <div style={{fontSize:32,marginBottom:8}}>📥</div>
              <p style={{fontWeight:600,fontSize:14}}>{isDragActive?'Drop files...':'Drag files or click to browse'}</p>
              <p style={{fontSize:12,color:'var(--text-muted)',marginTop:4}}>jpg · png · mp4 · pdf · pptx</p>
            </div>
            {droppedFiles.length > 0 && (
              <div style={{marginTop:10,display:'flex',flexDirection:'column',gap:4}}>
                {droppedFiles.map((f,i) => (
                  <div key={i} style={{display:'flex',alignItems:'center',gap:8,padding:'6px 10px',
                    background:'var(--bg-main)',borderRadius:'var(--radius-sm)',fontSize:13}}>
                    <span style={{flex:1}}>{f.name}</span>
                    <span style={{color:'var(--text-muted)',fontSize:11}}>{(f.size/1024/1024).toFixed(1)} MB</span>
                    <button onClick={() => setDroppedFiles(p=>p.filter((_,j)=>j!==i))}
                      style={{background:'none',border:'none',cursor:'pointer',color:'var(--danger)'}}>
                      <X size={13}/>
                    </button>
                  </div>
                ))}
              </div>
            )}
          </div>
        )}
      </Modal>

      {/* ── Edit Modal ───────────────────────────────────── */}
      <Modal open={!!editModal} onClose={() => setEditModal(null)}
        title={`Edit — ${editModal?.file_name || ''}`}
        footer={<>
          <Button variant="secondary" onClick={() => setEditModal(null)}>Cancel</Button>
          <Button variant="primary" loading={editMut.isPending}
            onClick={() => editMut.mutate({ id: editModal.id, body: {
              duration_seconds: Number(editForm.duration_seconds),
              start_date: editForm.start_date || undefined,
              end_date:   editForm.end_date   || undefined,
            }})}>Save Changes</Button>
        </>}>
        <div className="form-grid">
          <div style={{padding:'10px 14px',background:'var(--bg-main)',borderRadius:'var(--radius-sm)',
            border:'1px solid var(--border)',gridColumn:'1/-1'}}>
            <div style={{fontSize:12,color:'var(--text-muted)',marginBottom:2}}>File</div>
            <div style={{fontWeight:600}}>{editModal?.file_name}</div>
          </div>
          <Field label="Duration (seconds)">
            <Input type="number" min={1} value={editForm.duration_seconds}
              onChange={e => setEditForm(f=>({...f,duration_seconds:e.target.value}))}/>
          </Field>
          <Field label="Start Date">
            <Input type="date" value={editForm.start_date}
              onChange={e => setEditForm(f=>({...f,start_date:e.target.value}))}/>
          </Field>
          <Field label="End Date" hint="Leave empty = no expiry">
            <Input type="date" value={editForm.end_date}
              onChange={e => setEditForm(f=>({...f,end_date:e.target.value}))}/>
          </Field>
        </div>
      </Modal>

      <ConfirmModal open={!!delModal} onClose={() => setDelModal(null)}
        title="Delete Assignment" message={`Remove assignment for "${delModal?.file_name}"?`}
        loading={delMut.isPending} onConfirm={() => delMut.mutate(delModal.id)}/>
    </div>
  );
}
// src/app/(employee)/employee/dashboard/page.js
'use client';
import { useAuth } from '../../../../lib/auth';
import { useQuery } from '@tanstack/react-query';
import { getUsers, getDisplay } from '../../../../lib/api';
import { fmt } from '../../../../lib/utils';
import Card from '../../../../components/ui/Card';
import Badge from '../../../../components/ui/Badge';
import Button from '../../../../components/ui/Button';
import StatCard from '../../../../components/ui/StatCard';
import Link from 'next/link';
import { Monitor, Upload, GitBranch, Clock } from 'lucide-react';

export default function EmployeeDashboard() {
  const { user } = useAuth();

  // Fetch the employee's own user record to get assignments
  const { data: usersData } = useQuery({
    queryKey: ['users'],
    queryFn: getUsers,
  });

  const me = usersData?.users?.find(u => u.username === user?.username);

  // Fetch assigned display if we have one
  const { data: displayData } = useQuery({
    queryKey: ['display', me?.assigned_display_id],
    queryFn: () => getDisplay(me.assigned_display_id),
    enabled: !!me?.assigned_display_id,
    refetchInterval: 15_000,
  });

  const display = displayData?.display;

  return (
    <div>
      <div className="page-header">
        <div>
          <h2>My Dashboard</h2>
          <p>Welcome back, {user?.username} — here's your current assignment</p>
        </div>
        <Link href="/employee/media">
          <Button variant="primary"><Upload size={16} /> Upload Media</Button>
        </Link>
      </div>

      {/* Assignment summary */}
      <div style={{ display:'grid', gridTemplateColumns:'repeat(auto-fit,minmax(200px,1fr))', gap:16, marginBottom:24 }}>
        <StatCard
          icon={GitBranch}
          label="My Production Line"
          value={me?.production_line_name || '—'}
          color="primary"
        />
        <StatCard
          icon={Monitor}
          label="My Display"
          value={me?.display_number || '—'}
          color="secondary"
        />
        <StatCard
          icon={Monitor}
          label="Display Status"
          value={display ? display.status : '—'}
          color={display?.status === 'ONLINE' ? 'success' : 'danger'}
        />
        <StatCard
          icon={Clock}
          label="Uptime Today"
          value={display?.uptime_today_minutes
            ? `${Math.floor(display.uptime_today_minutes/60)}h ${display.uptime_today_minutes%60}m`
            : '—'}
          color="warning"
        />
      </div>

      <div className="two-col">
        {/* Display Status Card */}
        <Card title="My Display" subtitle={me?.display_number || 'No display assigned'}>
          {!me?.assigned_display_id ? (
            <div className="empty">
              <div className="empty__icon">📺</div>
              <div className="empty__title">No display assigned</div>
              <p>Contact your admin to get a display assignment</p>
            </div>
          ) : !display ? (
            <div className="empty"><div className="spinner" style={{ margin:'0 auto' }} /></div>
          ) : (
            <div style={{ display:'flex', flexDirection:'column', gap:14 }}>
              {/* Status */}
              <div style={{ display:'flex', justifyContent:'space-between', alignItems:'center', padding:'12px 14px', background:'var(--bg-main)', borderRadius:'var(--radius-sm)' }}>
                <span style={{ fontSize:13, color:'var(--text-muted)', fontWeight:600 }}>Status</span>
                <Badge variant={display.status==='ONLINE'?'success':'danger'} dot>{display.status}</Badge>
              </div>

              {/* Volume */}
              <div style={{ display:'flex', justifyContent:'space-between', alignItems:'center', padding:'12px 14px', background:'var(--bg-main)', borderRadius:'var(--radius-sm)' }}>
                <span style={{ fontSize:13, color:'var(--text-muted)', fontWeight:600 }}>Volume</span>
                <span style={{ fontSize:14, fontWeight:700 }}>{display.volume_level}%</span>
              </div>

              {/* Temperature */}
              {display.temperature && (
                <div style={{ display:'flex', justifyContent:'space-between', alignItems:'center', padding:'12px 14px', background:'var(--bg-main)', borderRadius:'var(--radius-sm)' }}>
                  <span style={{ fontSize:13, color:'var(--text-muted)', fontWeight:600 }}>Temperature</span>
                  <span style={{
                    fontSize:14, fontWeight:700,
                    color: display.temperature_status === 'critical' ? 'var(--danger)'
                         : display.temperature_status === 'warning'  ? 'var(--warning)'
                         : 'var(--success)'
                  }}>
                    {display.temperature}
                    {display.temperature_status && ` (${display.temperature_status})`}
                  </span>
                </div>
              )}

              {/* Last heartbeat */}
              <div style={{ display:'flex', justifyContent:'space-between', alignItems:'center', padding:'12px 14px', background:'var(--bg-main)', borderRadius:'var(--radius-sm)' }}>
                <span style={{ fontSize:13, color:'var(--text-muted)', fontWeight:600 }}>Last Seen</span>
                <span style={{ fontSize:13 }}>{fmt.ago(display.last_heartbeat)}</span>
              </div>

              {/* Content loops */}
              <div style={{ display:'flex', justifyContent:'space-between', alignItems:'center', padding:'12px 14px', background:'var(--bg-main)', borderRadius:'var(--radius-sm)' }}>
                <span style={{ fontSize:13, color:'var(--text-muted)', fontWeight:600 }}>Loops Today</span>
                <span style={{ fontSize:14, fontWeight:700 }}>{display.content_loops_today || 0}</span>
              </div>
            </div>
          )}
        </Card>

        {/* Quick actions */}
        <Card title="Quick Actions">
          <div style={{ display:'flex', flexDirection:'column', gap:12 }}>
            <Link href="/employee/media">
              <div style={{
                display:'flex', alignItems:'center', gap:14, padding:'16px',
                background:'var(--primary-10)', borderRadius:'var(--radius-md)',
                cursor:'pointer', border:'1px solid var(--primary)', transition:'all .18s'
              }}>
                <div style={{ width:44, height:44, borderRadius:'var(--radius-md)', background:'var(--primary)', display:'flex', alignItems:'center', justifyContent:'center' }}>
                  <Upload size={20} color="white" />
                </div>
                <div>
                  <div style={{ fontWeight:700, color:'var(--primary)', fontSize:14 }}>Upload to Library</div>
                  <div style={{ fontSize:12, color:'var(--text-muted)' }}>Add files to media bucket</div>
                </div>
              </div>
            </Link>

            <Link href="/employee/media">
              <div style={{
                display:'flex', alignItems:'center', gap:14, padding:'16px',
                background:'var(--bg-main)', borderRadius:'var(--radius-md)',
                cursor:'pointer', border:'1px solid var(--border)', transition:'all .18s'
              }}>
                <div style={{ width:44, height:44, borderRadius:'var(--radius-md)', background:'var(--secondary)', display:'flex', alignItems:'center', justifyContent:'center' }}>
                  <Monitor size={20} color="white" />
                </div>
                <div>
                  <div style={{ fontWeight:700, color:'var(--text-heading)', fontSize:14 }}>Direct TV Upload</div>
                  <div style={{ fontSize:12, color:'var(--text-muted)' }}>Push files straight to display</div>
                </div>
              </div>
            </Link>
          </div>
        </Card>
      </div>
    </div>
  );
}
'use client';
import { useState, useCallback } from 'react';
import { useDropzone } from 'react-dropzone';
import { useQuery } from '@tanstack/react-query';
import { uploadFiles, directUpload, getLines, getDisplays } from '../../../../lib/api';
import { useToast } from '../../../../components/ui/Toast';
import Card from '../../../../components/ui/Card';
import Button from '../../../../components/ui/Button';
import { Field, Input, Select } from '../../../../components/ui/Input';
import { Upload, Tv, X } from 'lucide-react';

export default function EmployeeMedia() {
  const toast = useToast();

const { data: lineData }    = useQuery({ queryKey:['lines',    'EMPLOYEE'], queryFn: getLines });
const { data: displayData } = useQuery({ queryKey:['displays', 'EMPLOYEE'], queryFn: getDisplays });
  const lines    = lineData?.lines       || [];
  const displays = displayData?.displays || [];

  const [folderName,  setFolderName]  = useState('');
  const [bucketFiles, setBucketFiles] = useState([]);
  const [uploading,   setUploading]   = useState(false);

  const [lineId,      setLineId]      = useState('');
  const [tvNumber,    setTvNumber]    = useState('');
  const [duration,    setDuration]    = useState('10');
  const [tvFiles,     setTvFiles]     = useState([]);
  const [tvUploading, setTvUploading] = useState(false);

  const onBucketDrop = useCallback((accepted) => {
    setBucketFiles(prev => [...prev, ...accepted]);
  }, []);

  const onTvDrop = useCallback((accepted) => {
    setTvFiles(prev => [...prev, ...accepted]);
  }, []);

  const {
    getRootProps: getBucketRootProps,
    getInputProps: getBucketInputProps,
    isDragActive: isBucketDragActive,
  } = useDropzone({ onDrop: onBucketDrop });

  const {
    getRootProps: getTvRootProps,
    getInputProps: getTvInputProps,
    isDragActive: isTvDragActive,
  } = useDropzone({ onDrop: onTvDrop });

  const handleBucketUpload = async () => {
    if (!folderName.trim()) return toast('Folder name is required', 'warning');
    if (!bucketFiles.length) return toast('Select at least one file', 'warning');
    setUploading(true);
    try {
      await uploadFiles(folderName.trim(), bucketFiles);
      setBucketFiles([]);
      setFolderName('');
      toast(`Uploaded ${bucketFiles.length} file(s) to "${folderName}"`);
    } catch (e) {
      toast(e.message, 'danger');
    } finally {
      setUploading(false);
    }
  };

  const handleTvUpload = async () => {
    if (!lineId)         return toast('Select a production line', 'warning');
    if (!tvNumber)       return toast('Select a target display', 'warning');
    if (!tvFiles.length) return toast('Select at least one file', 'warning');
    setTvUploading(true);
    try {
      const form = new FormData();
      form.append('production_line_id', lineId);
      form.append('display_number', tvNumber);
      form.append('duration', duration);
      tvFiles.forEach(f => form.append('images', f));
      await directUpload(form);
      setTvFiles([]);
      setLineId('');
      setTvNumber('');
      toast('Files uploaded directly to TV!');
    } catch (e) {
      toast(e.message, 'danger');
    } finally {
      setTvUploading(false);
    }
  };

  const dropZoneStyle = (active) => ({
    border: `2px dashed ${active ? 'var(--primary)' : 'var(--border)'}`,
    borderRadius: 'var(--radius-md)',
    padding: 32,
    textAlign: 'center',
    cursor: 'pointer',
    background: active ? 'var(--primary-10)' : 'var(--bg-main)',
    transition: 'all .18s',
    userSelect: 'none',
  });

  const FileList = ({ files, setList }) =>
    files.length > 0 ? (
      <div style={{ display:'flex', flexDirection:'column', gap:6 }}>
        {files.map((f, i) => (
          <div key={i} style={{ display:'flex', alignItems:'center', gap:10, padding:'8px 12px', background:'var(--bg-main)', borderRadius:'var(--radius-sm)', fontSize:13 }}>
            <span>📄</span>
            <span style={{ flex:1, overflow:'hidden', textOverflow:'ellipsis', whiteSpace:'nowrap' }}>{f.name}</span>
            <span style={{ color:'var(--text-muted)', flexShrink:0, fontSize:12 }}>{(f.size/1024/1024).toFixed(1)} MB</span>
            <button onClick={() => setList(p => p.filter((_, j) => j !== i))}
              style={{ color:'var(--danger)', background:'none', border:'none', cursor:'pointer', display:'flex', alignItems:'center' }}>
              <X size={14} />
            </button>
          </div>
        ))}
      </div>
    ) : null;

  return (
    <div>
      <div className="page-header">
        <div>
          <h2>Upload Media</h2>
          <p>Upload to media library or directly to a TV display</p>
        </div>
      </div>

      <div className="two-col">

        {/* Bucket Upload */}
        <Card title="Upload to Media Library" subtitle="Files go to your media bucket for use in publish flows">
          <div className="form-grid">
            <Field label="Folder Name *" hint="Files will be grouped under this folder">
              <Input
                placeholder="e.g. spring-promo-2026"
                value={folderName}
                onChange={e => setFolderName(e.target.value)}
              />
            </Field>

            <div {...getBucketRootProps()} style={dropZoneStyle(isBucketDragActive)}>
              <input {...getBucketInputProps()} />
              <div style={{ fontSize:36, marginBottom:8 }}>📥</div>
              <p style={{ fontWeight:600, color:'var(--text-heading)', fontSize:14 }}>
                {isBucketDragActive ? 'Drop files here…' : 'Drag files here or click to browse'}
              </p>
              <p style={{ fontSize:12, color:'var(--text-muted)', marginTop:4 }}>
                Images, videos, PDFs, presentations
              </p>
            </div>

            <FileList files={bucketFiles} setList={setBucketFiles} />

            <Button variant="primary" loading={uploading} onClick={handleBucketUpload} style={{ width:'100%' }}>
              <Upload size={16} />
              Upload to Library {bucketFiles.length ? `(${bucketFiles.length})` : ''}
            </Button>
          </div>
        </Card>

        {/* Direct TV Upload */}
        <Card title="Direct TV Upload" subtitle="Upload files directly to a specific display — bypasses media library">
          <div className="form-grid">
            <Field label="Production Line *">
              <Select value={lineId} onChange={e => setLineId(e.target.value)}>
                <option value="">Select line...</option>
                {lines.map(l => (
                  <option key={l.id} value={l.id}>{l.production_line_name}</option>
                ))}
              </Select>
            </Field>

            <Field label="Target Display *">
              <Select value={tvNumber} onChange={e => setTvNumber(e.target.value)}>
                <option value="">Select display...</option>
                {displays.map(d => (
                  <option key={d.id} value={d.display_number}>
                    {d.display_name} ({d.display_number})
                  </option>
                ))}
              </Select>
            </Field>

            <Field label="Duration (seconds)" hint="For images/PDFs only">
              <Input type="number" min={1} value={duration} onChange={e => setDuration(e.target.value)} />
            </Field>

            <div {...getTvRootProps()} style={dropZoneStyle(isTvDragActive)}>
              <input {...getTvInputProps()} />
              <div style={{ fontSize:36, marginBottom:8 }}>📺</div>
              <p style={{ fontWeight:600, color:'var(--text-heading)', fontSize:14 }}>
                {isTvDragActive ? 'Drop files here…' : 'Drag files for this TV'}
              </p>
              <p style={{ fontSize:12, color:'var(--text-muted)', marginTop:4 }}>
                Images, videos, PDFs, presentations
              </p>
            </div>

            <FileList files={tvFiles} setList={setTvFiles} />

            <Button variant="secondary" loading={tvUploading} onClick={handleTvUpload} style={{ width:'100%' }}>
              <Tv size={16} />
              Upload to TV {tvFiles.length ? `(${tvFiles.length})` : ''}
            </Button>
          </div>
        </Card>

      </div>
    </div>
  );
}'use client';
// src/app/(employee)/employee/media-bucket/page.js
import { useState, useCallback } from 'react';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { getFolders, getFolderFiles, deleteMediaFile, deleteFolder, uploadFiles } from '../../../../lib/api';
import { fmt } from '../../../../lib/utils';
import { useToast } from '../../../../components/ui/Toast';
import Card     from '../../../../components/ui/Card';
import Button   from '../../../../components/ui/Button';
import Modal    from '../../../../components/ui/Modal';
import ConfirmModal from '../../../../components/ui/ConfirmModal';
import { Field, Input } from '../../../../components/ui/Input';
import { Upload, Trash2, X, Plus } from 'lucide-react';
import { useDropzone } from 'react-dropzone';

const thumbUrl = (filePath) => {
  if (!filePath) return null;
  const clean = filePath.replace(/^\/+/, '').replace(/^uploads?\//, '');
  return `/api/logo?path=/uploads/${clean}`;
};

const FILE_ICON = { video:'🎬', image:'🖼️', pdf:'📄', presentation:'📊', document:'📝', spreadsheet:'📗' };

export default function EmployeeMediaBucket() {
  const toast = useToast();
  const qc    = useQueryClient();
  const invFolders = () => qc.invalidateQueries({ queryKey:['emp-folders'] });

  const { data: foldersData, isLoading } = useQuery({ queryKey:['emp-folders'], queryFn: getFolders });
  const folders = foldersData?.folders || [];

  const [uploadModal,   setUploadModal]   = useState(false);
  const [addToFolder,   setAddToFolder]   = useState(null);
  const [folderName,    setFolderName]    = useState('');
  const [files,         setFiles]         = useState([]);
  const [uploading,     setUploading]     = useState(false);
  const [previewFile,   setPreviewFile]   = useState(null);
  const [expandFolder,  setExpandFolder]  = useState(null);
  const [deleteFileM,   setDeleteFileM]   = useState(null);
  const [deleteFolderM, setDeleteFolderM] = useState(null);

  const { data: filesData } = useQuery({
    queryKey: ['emp-folder-files', expandFolder],
    queryFn:  () => getFolderFiles(expandFolder),
    enabled:  !!expandFolder,
  });
  const folderFiles = filesData?.files || [];

  const onDrop = useCallback(a => setFiles(p => [...p, ...a]), []);
  const { getRootProps, getInputProps, isDragActive } = useDropzone({ onDrop });

  const delFileMut = useMutation({
    mutationFn: deleteMediaFile,
    onSuccess: () => {
      qc.invalidateQueries({ queryKey:['emp-folders'] });
      qc.invalidateQueries({ queryKey:['emp-folder-files', expandFolder] });
      setDeleteFileM(null);
      toast('File deleted');
    },
    onError: (e) => toast(e.message, 'danger'),
  });

  const delFolderMut = useMutation({
    mutationFn: deleteFolder,
    onSuccess: () => {
      invFolders();
      setDeleteFolderM(null);
      setExpandFolder(null);
      toast('Folder deleted');
    },
    onError: (e) => toast(e.message, 'danger'),
  });

  const handleUpload = async () => {
    const target = addToFolder || folderName.trim();
    if (!target)       return toast('Enter folder name', 'warning');
    if (!files.length) return toast('Select files', 'warning');
    setUploading(true);
    try {
      await uploadFiles(target, files);
      invFolders();
      qc.invalidateQueries({ queryKey:['emp-folder-files', target] });
      setUploadModal(false);
      setFolderName(''); setAddToFolder(null); setFiles([]);
      toast(`✅ Uploaded ${files.length} file(s) to "${target}"`);
    } catch(e) { toast(e.message, 'danger'); }
    finally { setUploading(false); }
  };

  const openUpload = () => {
    setAddToFolder(null); setFiles([]); setFolderName('');
    setUploadModal(true);
  };

  const openAddFiles = (folderNameStr) => {
    setAddToFolder(folderNameStr); setFiles([]);
    setUploadModal(true);
  };

  return (
    <div>
      <div className="page-header">
        <div>
          <h2>My Media Bucket</h2>
          <p>Your personal media library — only your uploaded files</p>
        </div>
        <Button variant="primary" onClick={openUpload}>
          <Upload size={16}/> Upload Files
        </Button>
      </div>

      {/* ── FOLDER GRID — same design as admin ── */}
      <div style={{ display:'grid', gridTemplateColumns:'repeat(auto-fill,minmax(220px,1fr))', gap:16 }}>
        {isLoading && [...Array(4)].map((_,i) => (
          <div key={i} className="skeleton" style={{ height:130, borderRadius:'var(--radius-lg)' }}/>
        ))}

        {folders.map(folder => (
          <Card key={folder.folder_name} flat style={{ transition:'all .18s', cursor:'pointer' }}>
            {/* Top row: icon + action buttons */}
            <div style={{ display:'flex', alignItems:'flex-start', justifyContent:'space-between', marginBottom:12 }}>
              <div style={{ width:44, height:44, borderRadius:'var(--radius-md)',
                background:'var(--primary-10)', display:'flex', alignItems:'center',
                justifyContent:'center', fontSize:22 }}>
                📁
              </div>
              <div style={{ display:'flex', gap:4 }}>
                {/* Add files to this folder */}
                <Button variant="ghost" size="sm" title="Add more files"
                  onClick={e => { e.stopPropagation(); openAddFiles(folder.folder_name); }}>
                  <Plus size={13} color="var(--primary)"/>
                </Button>
                {/* Delete folder */}
                <Button variant="ghost" size="sm" title="Delete folder"
                  onClick={e => { e.stopPropagation(); setDeleteFolderM(folder); }}>
                  <Trash2 size={13} color="var(--danger)"/>
                </Button>
              </div>
            </div>

            {/* Folder info — click to expand */}
            <div onClick={() => setExpandFolder(expandFolder === folder.folder_name ? null : folder.folder_name)}>
              <div style={{ fontWeight:700, fontSize:14, color:'var(--text-heading)', marginBottom:4 }}>
                {folder.folder_name}
              </div>
              <div style={{ fontSize:12, color:'var(--text-muted)' }}>
                {folder.file_count} file{folder.file_count!==1?'s':''} · {folder.total_size_mb || 0} MB
              </div>
            </div>
          </Card>
        ))}

        {!isLoading && folders.length === 0 && (
          <Card style={{ gridColumn:'1/-1' }}>
            <div className="empty">
              <div className="empty__icon">📁</div>
              <div className="empty__title">No folders yet</div>
              <p style={{ marginBottom:16 }}>Upload your first files to create a folder</p>
              <Button variant="primary" onClick={openUpload}>
                <Upload size={14}/> Upload Files
              </Button>
            </div>
          </Card>
        )}
      </div>

      {/* ── EXPANDED FOLDER FILES ── */}
      {expandFolder && (
        <Card title={`📂 ${expandFolder}`} style={{ marginTop:20 }}>
          {/* Image thumbnails row */}
          {folderFiles.some(fl => fl.file_type === 'image') && (
            <div style={{ display:'flex', flexWrap:'wrap', gap:8, marginBottom:12 }}>
              {folderFiles.filter(fl => fl.file_type === 'image').map(fl => (
                <div key={fl.id} onClick={() => setPreviewFile(fl)}
                  style={{ width:72, height:72, borderRadius:8, overflow:'hidden',
                    cursor:'pointer', border:'2px solid var(--border)' }}>
                  <img src={thumbUrl(fl.file_path)} alt={fl.file_name}
                    style={{ width:'100%', height:'100%', objectFit:'cover' }}
                    onError={e => { e.target.parentElement.innerHTML = '<div style="width:100%;height:100%;display:flex;align-items:center;justify-content:center;font-size:28px">🖼️</div>'; }}/>
                </div>
              ))}
            </div>
          )}

          {/* All files list */}
          <div style={{ display:'flex', flexDirection:'column', gap:6 }}>
            {folderFiles.map(fl => (
              <div key={fl.id} style={{ display:'flex', alignItems:'center', gap:10,
                padding:'8px 12px', background:'var(--bg-main)', borderRadius:'var(--radius-sm)' }}>
                <span style={{ fontSize:18 }}>{FILE_ICON[fl.file_type] || '📄'}</span>
                <div style={{ flex:1, minWidth:0 }}>
                  <div style={{ fontSize:13, fontWeight:600, overflow:'hidden',
                    textOverflow:'ellipsis', whiteSpace:'nowrap' }}>
                    {fl.file_name}
                  </div>
                  <div style={{ fontSize:11, color:'var(--text-muted)' }}>
                    {fl.file_size_mb} MB
                  </div>
                </div>
                <Button variant="ghost" size="sm" onClick={() => setDeleteFileM(fl)}>
                  <Trash2 size={13} color="var(--danger)"/>
                </Button>
              </div>
            ))}
            {folderFiles.length === 0 && (
              <div style={{ textAlign:'center', color:'var(--text-muted)', fontSize:13, padding:16 }}>
                No files in this folder
              </div>
            )}
          </div>
        </Card>
      )}

      {/* ── Upload Modal ── */}
      <Modal
        open={uploadModal}
        onClose={() => { setUploadModal(false); setAddToFolder(null); setFiles([]); }}
        title={addToFolder ? `Add Files to "${addToFolder}"` : 'Upload to My Media Bucket'}
        footer={<>
          <Button variant="secondary" onClick={() => { setUploadModal(false); setAddToFolder(null); setFiles([]); }}>
            Cancel
          </Button>
          <Button variant="primary" loading={uploading} onClick={handleUpload}>
            <Upload size={14}/> Upload {files.length > 0 ? `(${files.length})` : ''}
          </Button>
        </>}>
        <div className="form-grid">

          {/* Folder name — locked if adding to existing */}
          <Field label={addToFolder ? 'Folder' : 'Folder Name *'}
            hint={addToFolder ? `Files will be added to "${addToFolder}"` : 'Files grouped under this name'}>
            {addToFolder ? (
              <div style={{ padding:'10px 14px', background:'var(--primary-10)',
                border:'1px solid var(--primary)', borderRadius:'var(--radius-sm)',
                fontWeight:700, color:'var(--primary)', fontSize:14,
                display:'flex', alignItems:'center', justifyContent:'space-between' }}>
                <span>📁 {addToFolder}</span>
                <span style={{ fontSize:11, fontWeight:400, color:'var(--text-muted)' }}>locked</span>
              </div>
            ) : (
              <Input placeholder="e.g. my-promo-june" value={folderName}
                onChange={e => setFolderName(e.target.value)}/>
            )}
          </Field>

          {/* Dropzone */}
          <div {...getRootProps()} style={{
            border:`2px dashed ${isDragActive ? 'var(--primary)' : 'var(--border)'}`,
            borderRadius:'var(--radius-md)', padding:28, textAlign:'center', cursor:'pointer',
            background: isDragActive ? 'var(--primary-10)' : 'var(--bg-main)', transition:'all .18s' }}>
            <input {...getInputProps()}/>
            <div style={{ fontSize:36, marginBottom:8 }}>📥</div>
            <p style={{ fontWeight:600, fontSize:14 }}>
              {isDragActive ? 'Drop files...' : 'Drag files or click to browse'}
            </p>
            <p style={{ fontSize:12, color:'var(--text-muted)', marginTop:4 }}>
              Images, videos, PDFs, presentations
            </p>
          </div>

          {/* Selected files */}
          {files.length > 0 && (
            <div style={{ display:'flex', flexDirection:'column', gap:6 }}>
              {files.map((f, i) => (
                <div key={i} style={{ display:'flex', alignItems:'center', gap:10,
                  padding:'7px 12px', background:'var(--bg-main)',
                  borderRadius:'var(--radius-sm)', fontSize:13 }}>
                  <span>📄</span>
                  <span style={{ flex:1, overflow:'hidden', textOverflow:'ellipsis', whiteSpace:'nowrap' }}>
                    {f.name}
                  </span>
                  <span style={{ color:'var(--text-muted)', fontSize:12 }}>
                    {(f.size/1024/1024).toFixed(1)} MB
                  </span>
                  <button onClick={() => setFiles(p => p.filter((_,j) => j !== i))}
                    style={{ color:'var(--danger)', background:'none', border:'none', cursor:'pointer' }}>
                    <X size={14}/>
                  </button>
                </div>
              ))}
            </div>
          )}
        </div>
      </Modal>

      {/* Image preview lightbox */}
      {previewFile && (
        <div onClick={() => setPreviewFile(null)}
          style={{ position:'fixed', inset:0, background:'rgba(0,0,0,.85)', zIndex:1000,
            display:'flex', alignItems:'center', justifyContent:'center', padding:24 }}>
          <div onClick={e => e.stopPropagation()}>
            <div style={{ fontSize:13, color:'rgba(255,255,255,.7)', marginBottom:8, textAlign:'center' }}>
              {previewFile.file_name}
            </div>
            <img src={thumbUrl(previewFile.file_path)} alt={previewFile.file_name}
              style={{ maxWidth:'85vw', maxHeight:'80vh', borderRadius:8, objectFit:'contain' }}/>
          </div>
        </div>
      )}

      <ConfirmModal
        open={!!deleteFileM} onClose={() => setDeleteFileM(null)}
        title="Delete File"
        message={`Delete "${deleteFileM?.file_name}"?`}
        loading={delFileMut.isPending}
        onConfirm={() => delFileMut.mutate(deleteFileM.id)}/>

      <ConfirmModal
        open={!!deleteFolderM} onClose={() => setDeleteFolderM(null)}
        title="Delete Folder"
        message={`Delete folder "${deleteFolderM?.folder_name}" and ALL its files?`}
        loading={delFolderMut.isPending}
        onConfirm={() => delFolderMut.mutate(deleteFolderM.folder_name)}/>
    </div>
  );
}'use client';
// src/app/(employee)/employee/publish/page.js
// Employee publishes their own media to their assigned production line TVs
import { useState, useCallback } from 'react';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { getLines, getFolders, getFolderFiles, publishContent, uploadFiles } from '../../../../lib/api';
import { useToast } from '../../../../components/ui/Toast';
import Card   from '../../../../components/ui/Card';
import Badge  from '../../../../components/ui/Badge';
import Button from '../../../../components/ui/Button';
import { Field, Input, Select } from '../../../../components/ui/Input';
import { Send, X } from 'lucide-react';
import { useDropzone } from 'react-dropzone';

const FILE_ICON = { video:'🎬', image:'🖼️', pdf:'📄', presentation:'📊' };
const TABS = ['From My Library', 'Upload & Publish'];

export default function EmployeePublish() {
  const toast = useToast();
  const qc    = useQueryClient();

  // Employee's assigned lines (backend filters automatically)
  const { data: lineData }    = useQuery({ queryKey:['emp-lines'],   queryFn: getLines });
  const { data: foldersData } = useQuery({ queryKey:['emp-folders'], queryFn: getFolders });
  const lines   = lineData?.lines     || [];
  const folders = foldersData?.folders || [];

  const [tab,        setTab]        = useState('From My Library');
  const [lineId,     setLineId]     = useState('');
  const [folder,     setFolder]     = useState('');
  const [duration,   setDuration]   = useState('10');
  const [selFiles,   setSelFiles]   = useState([]);
  const [publishing, setPublishing] = useState(false);

  // Upload & Publish tab
  const [upFolder,   setUpFolder]   = useState('');
  const [upFiles,    setUpFiles]    = useState([]);
  const onDrop = useCallback(a => setUpFiles(p => [...p, ...a]), []);
  const { getRootProps, getInputProps, isDragActive } = useDropzone({ onDrop });

  // Load files from selected folder
  const { data: folderFilesData } = useQuery({
    queryKey: ['emp-pub-folder', folder],
    queryFn:  () => getFolderFiles(folder),
    enabled:  !!folder && tab === 'From My Library',
  });
  const folderFiles = folderFilesData?.files || [];

  const toggleFile = (id) => setSelFiles(p => p.includes(id) ? p.filter(x=>x!==id) : [...p, id]);

  const handlePublish = async () => {
    if (!lineId) return toast('Select a production line', 'warning');

    if (tab === 'From My Library') {
      if (!folder) return toast('Select a folder', 'warning');
      setPublishing(true);
      try {
        const res = await publishContent({
          production_line_id: Number(lineId),
          folder_name:        folder,
          duration:           Number(duration),
          file_ids:           selFiles.length > 0 ? selFiles : undefined,
        });
        setSelFiles([]); setFolder('');
        toast(`✅ Published to ${res.tv_count} TV(s)!`);
      } catch(e) { toast(e.message, 'danger'); }
      finally { setPublishing(false); }
    } else {
      if (!upFolder.trim()) return toast('Enter folder name', 'warning');
      if (!upFiles.length)  return toast('Select files', 'warning');
      setPublishing(true);
      try {
        await uploadFiles(upFolder.trim(), upFiles);
        qc.invalidateQueries({ queryKey: ['emp-folders'] });
        const res = await publishContent({
          production_line_id: Number(lineId),
          folder_name:        upFolder.trim(),
          duration:           Number(duration),
        });
        setUpFiles([]); setUpFolder('');
        toast(`✅ Uploaded & published to ${res.tv_count} TV(s)!`);
      } catch(e) { toast(e.message, 'danger'); }
      finally { setPublishing(false); }
    }
  };

  return (
    <div>
      <div className="page-header">
        <div><h2>Publish Content</h2><p>Push your media files to your assigned TVs</p></div>
      </div>

      <Card>
        <div className="form-grid">

          {/* Tab switcher */}
          <div style={{ display:'flex', borderRadius:'var(--radius-sm)', overflow:'hidden', border:'1px solid var(--border)', width:'fit-content' }}>
            {TABS.map(t => (
              <button key={t} onClick={() => { setTab(t); setSelFiles([]); setUpFiles([]); }}
                style={{ padding:'9px 18px', fontSize:13, fontWeight:600, cursor:'pointer', border:'none',
                  background: tab===t?'var(--primary)':'white',
                  color:      tab===t?'white':'var(--text-body)', transition:'all .15s' }}>
                {t}
              </button>
            ))}
          </div>

          {/* Production line — pre-filtered to employee's assigned lines */}
          <Field label="Production Line *">
            <Select value={lineId} onChange={e => setLineId(e.target.value)}>
              <option value="">Select your line...</option>
              {lines.map(l => <option key={l.id} value={l.id}>{l.production_line_name}</option>)}
            </Select>
            {lines.length === 0 && (
              <div style={{ fontSize:12, color:'var(--warning)', marginTop:6 }}>
                No production line assigned — contact your admin
              </div>
            )}
          </Field>

          <Field label="Slide Duration (seconds)" hint="How long each image shows">
            <Input type="number" min={1} value={duration} onChange={e => setDuration(e.target.value)}/>
          </Field>

          {/* FROM MY LIBRARY */}
          {tab === 'From My Library' && (
            <>
              <Field label="My Folder *">
                <Select value={folder} onChange={e => { setFolder(e.target.value); setSelFiles([]); }}>
                  <option value="">Select your folder...</option>
                  {folders.map(f => <option key={f.folder_name} value={f.folder_name}>{f.folder_name} ({f.file_count} files)</option>)}
                </Select>
              </Field>

              {folder && folderFiles.length > 0 && (
                <div>
                  <div style={{ display:'flex', justifyContent:'space-between', alignItems:'center', marginBottom:8 }}>
                    <label style={{ fontSize:13, fontWeight:600 }}>
                      Select Files
                      <span style={{ fontSize:12, color:'var(--text-muted)', fontWeight:400, marginLeft:6 }}>
                        (leave unselected = publish all)
                      </span>
                    </label>
                    <button onClick={() => setSelFiles(selFiles.length===folderFiles.length ? [] : folderFiles.map(f=>f.id))}
                      style={{ fontSize:12, color:'var(--primary)', fontWeight:600, background:'none', border:'none', cursor:'pointer' }}>
                      {selFiles.length===folderFiles.length?'Deselect all':'Select all'}
                    </button>
                  </div>
                  <div style={{ display:'flex', flexDirection:'column', gap:6, maxHeight:220, overflowY:'auto' }}>
                    {folderFiles.map(f => {
                      const sel = selFiles.includes(f.id);
                      return (
                        <div key={f.id} onClick={() => toggleFile(f.id)}
                          style={{ display:'flex', alignItems:'center', gap:10, padding:'9px 12px',
                            borderRadius:'var(--radius-sm)', cursor:'pointer',
                            border:`1.5px solid ${sel?'var(--primary)':'var(--border)'}`,
                            background: sel?'var(--primary-10)':'white', transition:'all .15s' }}>
                          <div style={{ width:18, height:18, borderRadius:4,
                            border:`2px solid ${sel?'var(--primary)':'var(--border)'}`,
                            background:sel?'var(--primary)':'white',
                            display:'flex', alignItems:'center', justifyContent:'center', flexShrink:0 }}>
                            {sel && <span style={{ color:'white', fontSize:11, fontWeight:800 }}>✓</span>}
                          </div>
                          <span style={{ fontSize:16 }}>{FILE_ICON[f.file_type]||'📄'}</span>
                          <span style={{ fontSize:13, flex:1, overflow:'hidden', textOverflow:'ellipsis', whiteSpace:'nowrap' }}>{f.file_name}</span>
                          <Badge variant="primary">{f.file_type}</Badge>
                        </div>
                      );
                    })}
                  </div>
                  {selFiles.length === 0 && (
                    <div style={{ fontSize:12, color:'var(--text-muted)', marginTop:6 }}>All {folderFiles.length} files will be published</div>
                  )}
                </div>
              )}
            </>
          )}

          {/* UPLOAD & PUBLISH */}
          {tab === 'Upload & Publish' && (
            <>
              <Field label="Save to Folder" hint="Files uploaded here then published">
                <Input placeholder="e.g. promo-june" value={upFolder} onChange={e => setUpFolder(e.target.value)}/>
              </Field>
              <div {...getRootProps()} style={{ border:`2px dashed ${isDragActive?'var(--primary)':'var(--border)'}`, borderRadius:'var(--radius-md)', padding:28, textAlign:'center', cursor:'pointer', background:isDragActive?'var(--primary-10)':'var(--bg-main)', transition:'all .18s' }}>
                <input {...getInputProps()}/>
                <div style={{ fontSize:36, marginBottom:8 }}>📥</div>
                <p style={{ fontWeight:600, fontSize:14 }}>{isDragActive?'Drop files...':'Drag files or click'}</p>
              </div>
              <div style={{ display:'flex', flexDirection:'column', gap:6 }}>
                {upFiles.map((f,i) => (
                  <div key={i} style={{ display:'flex', alignItems:'center', gap:10, padding:'7px 12px', background:'var(--bg-main)', borderRadius:'var(--radius-sm)', fontSize:13 }}>
                    <span>📄</span>
                    <span style={{ flex:1, overflow:'hidden', textOverflow:'ellipsis', whiteSpace:'nowrap' }}>{f.name}</span>
                    <button onClick={() => setUpFiles(p=>p.filter((_,j)=>j!==i))} style={{ color:'var(--danger)', background:'none', border:'none', cursor:'pointer' }}><X size={14}/></button>
                  </div>
                ))}
              </div>
            </>
          )}

          <Button variant="primary" loading={publishing} onClick={handlePublish} style={{ width:'100%' }}>
            <Send size={15}/>
            {tab==='From My Library'
              ? `Publish ${selFiles.length>0?`${selFiles.length} file${selFiles.length>1?'s':''}`:'all files'} to TVs`
              : 'Upload & Publish to TVs'}
          </Button>
        </div>
      </Card>
    </div>
  );
}
// src/app/(superadmin)/layout.js
import Sidebar from '../../components/layout/Sidebar';
import Header  from '../../components/layout/Header';
export default function SALayout({ children }) {
  return (
    <div className="app-shell">
      <Sidebar />
      <Header />
      <main className="page-main">{children}</main>
    </div>
  );
}
// error.js — per route group error boundary
'use client';
import { useEffect } from 'react';
import Button from '../../components/ui/Button';
export default function ErrorPage({ error, reset }) {
  useEffect(() => { console.error(error); }, [error]);
  return (
    <div style={{display:'flex',flexDirection:'column',alignItems:'center',justifyContent:'center',minHeight:'60vh',textAlign:'center',gap:12}}>
      <div style={{fontSize:48}}>⚠️</div>
      <h2 style={{fontSize:20,fontWeight:700,color:'var(--text-heading)'}}>Something went wrong</h2>
      <p style={{color:'var(--text-muted)',fontSize:14,maxWidth:360}}>{error?.message || 'An unexpected error occurred'}</p>
      <Button variant="primary" onClick={reset}>Try Again</Button>
    </div>
  );
}
// loading.js — skeleton shown while page data loads
export default function Loading() {
  return (
    <div>
      <div style={{display:'flex',justifyContent:'space-between',alignItems:'center',marginBottom:24}}>
        <div><div className="skeleton" style={{width:200,height:28,marginBottom:8}} /><div className="skeleton" style={{width:140,height:16}} /></div>
        <div className="skeleton" style={{width:120,height:40}} />
      </div>
      <div style={{display:'grid',gridTemplateColumns:'repeat(auto-fit,minmax(200px,1fr))',gap:16,marginBottom:24}}>
        {[...Array(4)].map((_,i)=><div key={i} className="skeleton" style={{height:100,borderRadius:20}} />)}
      </div>
      <div className="skeleton" style={{height:300,borderRadius:20}} />
    </div>
  );
}
'use client';
// src/app/(superadmin)/clients/page.js
import { useState } from 'react';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { getClients, deleteClient, toggleClientStatus, upgradeStorage,
         changeSubscription, updateClient, upgradeDisplays } from '../../../lib/api';
import { fmt, daysLeft, subscriptionColor } from '../../../lib/utils';
import Card     from '../../../components/ui/Card';
import Badge    from '../../../components/ui/Badge';
import Button   from '../../../components/ui/Button';
import Modal    from '../../../components/ui/Modal';
import ConfirmModal from '../../../components/ui/ConfirmModal';
import ProgressBar  from '../../../components/ui/ProgressBar';
import { Field, Input, Select } from '../../../components/ui/Input';
import { useToast } from '../../../components/ui/Toast';
import { Plus, Trash2, HardDrive, Calendar, AlertTriangle, Edit, Monitor } from 'lucide-react';
import Link from 'next/link';

const PRICE_PER_DISPLAY  = 200;
const PRICE_PER_EXTRA_GB = 300;

const calcPrice = (devices, totalStorage) => {
  const base  = devices * PRICE_PER_DISPLAY;
  const extra = Math.max(0, totalStorage - devices) * PRICE_PER_EXTRA_GB;
  return base + extra;
};

export default function ClientsPage() {
  const toast = useToast();
  const qc    = useQueryClient();
  const inv   = () => qc.invalidateQueries({ queryKey: ['clients'] });

  const { data, isLoading } = useQuery({ queryKey: ['clients'], queryFn: getClients });
  const clients = data?.clients || [];

  // Modals
  const [storageModal, setStorageModal] = useState(null);
  const [planModal,    setPlanModal]    = useState(null);
  const [deleteModal,  setDeleteModal]  = useState(null);
  const [editModal,    setEditModal]    = useState(null);

  // Storage modal state
  const [addGb,       setAddGb]       = useState('1');
  const [planDays,    setPlanDays]    = useState('30');
  // Displays upgrade modal
  const [displaysModal, setDisplaysModal] = useState(null);
  const [addDisplays,   setAddDisplays]   = useState('1');

  // Displays upgrade derived values
  const addDisplaysNum     = Number(addDisplays) || 0;
  const dispClient         = displaysModal;
  const dispCurrentDevices = dispClient?.devices_required || 0;
  const dispCurrentStorage = dispClient?.total_storage_gb || 0;
  const dispCurrentPrice   = Number(dispClient?.pricing || 0);
  const dispPerGbRate      = dispCurrentStorage > 0 ? dispCurrentPrice / dispCurrentStorage : 0;
  const dispNewDevices     = dispCurrentDevices + addDisplaysNum;
  const dispNewStorage     = dispCurrentStorage + addDisplaysNum;
  const dispNewPrice       = Math.round(dispPerGbRate * dispNewStorage);
  const dispPriceIncrease  = dispNewPrice - dispCurrentPrice;

  // Edit modal state
  const [editForm, setEditForm] = useState({
    company_name:'', admin_email:'', contact_phone:'',
    requirement:'normal', devices_required:0, total_storage_gb:0,
  });

  const openEdit = (c) => {
    setEditForm({
      company_name:     c.company_name     || '',
      admin_email:      c.admin_email      || '',
      contact_phone:    c.contact_phone    || '',
      requirement:      c.requirement      || 'normal',
      devices_required: c.devices_required ?? 0,
      total_storage_gb: c.total_storage_gb ?? 0,
    });
    setEditModal(c);
  };

  // Derived pricing for edit modal — storage syncs instantly with devices
  const editDevices    = Number(editForm.devices_required) || 0;
  const editStorage    = Number(editForm.total_storage_gb) || editDevices;
  const editClient     = editModal;
  const editNewExtraGb = Math.max(0, editStorage - editDevices);
  const editNewPrice   = (editDevices * PRICE_PER_DISPLAY) + (editNewExtraGb * PRICE_PER_EXTRA_GB);
  const editOldPrice   = editClient ? Number(editClient.pricing || 0) : 0;

  // Storage upgrade pricing
  // Use existing price-per-GB rate from client (pricing / total_storage_gb)
  const addGbNum        = Number(addGb) || 0;
  const storageClient   = storageModal;
  const currentStorage  = storageClient?.total_storage_gb || 0;
  const oldPrice        = Number(storageClient?.pricing || 0);
  // Derive per-GB rate from current pricing
  const perGbRate       = currentStorage > 0 ? oldPrice / currentStorage : 0;
  const addedCost       = perGbRate * addGbNum;
  const newPrice        = oldPrice + addedCost;

  // Mutations
  const deleteMut = useMutation({
    mutationFn: (id) => deleteClient(id),
    onSuccess: () => { inv(); setDeleteModal(null); toast('Client deleted'); },
    onError:   (e) => toast(e.message, 'danger'),
  });
  const toggleMut = useMutation({
    mutationFn: (id) => toggleClientStatus(id),
    onSuccess: inv,
    onError:   (e) => toast(e.message, 'danger'),
  });
  const storageMut = useMutation({
    mutationFn: ({ id, gb }) => upgradeStorage(id, { additional_gb: Number(gb) }),
    onSuccess: () => { inv(); setStorageModal(null); toast('Storage upgraded!'); },
    onError:   (e) => toast(e.message, 'danger'),
  });
  const planMut = useMutation({
    mutationFn: ({ id, days }) => changeSubscription(id, { days: Number(days) }),
    onSuccess: () => { inv(); setPlanModal(null); toast('Subscription renewed!'); },
    onError:   (e) => toast(e.message, 'danger'),
  });
  const displaysMut = useMutation({
    mutationFn: ({ id, additional }) => upgradeDisplays(id, { additional_displays: Number(additional) }),
    onSuccess: () => { inv(); setDisplaysModal(null); toast('Displays upgraded!'); },
    onError:   (e) => toast(e.message, 'danger'),
  });

  const editMut = useMutation({
    mutationFn: ({ id, body }) => updateClient(id, body),
    onSuccess: () => { inv(); setEditModal(null); toast('Client updated!'); },
    onError:   (e) => toast(e.message, 'danger'),
  });

  const expiring = clients.filter(c => {
    const d = daysLeft(c.subscription_end);
    return d >= 0 && d <= 7 && c.is_active;
  });

  return (
    <div>
      <div className="page-header">
        <div>
          <h2>Clients</h2>
          <p>{clients.length} total · {clients.filter(c=>c.is_active).length} active</p>
        </div>
        <Link href="/clients/new">
          <Button variant="primary"><Plus size={16}/>New Client</Button>
        </Link>
      </div>

      {/* Expiry Warning */}
      {expiring.length > 0 && (
        <div style={{ background:'var(--warning-10)', border:'1px solid var(--warning)', borderRadius:'var(--radius-md)', padding:'14px 18px', marginBottom:20, display:'flex', alignItems:'flex-start', gap:12 }}>
          <AlertTriangle size={20} color="var(--warning)" style={{ flexShrink:0, marginTop:2 }}/>
          <div>
            <div style={{ fontWeight:700, color:'var(--warning)', marginBottom:6 }}>
              ⚠️ {expiring.length} subscription{expiring.length>1?'s':''} expiring within 7 days
            </div>
            <div style={{ display:'flex', flexWrap:'wrap', gap:8 }}>
              {expiring.map(c => {
                const d = daysLeft(c.subscription_end);
                return (
                  <div key={c.id} style={{ display:'flex', alignItems:'center', gap:8, padding:'4px 10px', background:'white', borderRadius:99, fontSize:13 }}>
                    <span style={{ fontWeight:600 }}>{c.company_name}</span>
                    <Badge variant={d<=2?'danger':'warning'}>{d===0?'Today!':`${d}d left`}</Badge>
                    <button onClick={() => { setPlanModal(c); setPlanDays('30'); }}
                      style={{ fontSize:11, color:'var(--primary)', fontWeight:700, background:'none', border:'none', cursor:'pointer' }}>
                      Renew →
                    </button>
                  </div>
                );
              })}
            </div>
          </div>
        </div>
      )}

      <Card>
        <div className="table-wrap">
          <table className="table">
            <thead>
              <tr>
                <th>Company</th><th>Admin</th>
                <th title="Click to edit displays">Displays</th>
                <th>Storage</th><th>Monthly</th>
                <th>Subscription</th><th>Status</th><th>Actions</th>
              </tr>
            </thead>
            <tbody>
              {isLoading && [...Array(3)].map((_,i) => (
                <tr key={i}><td colSpan={8}><div className="skeleton" style={{ height:20 }}/></td></tr>
              ))}
              {clients.map(c => {
                const d   = daysLeft(c.subscription_end);
                const pct = c.total_storage_gb ? Math.round((c.used_storage_gb / c.total_storage_gb) * 100) : 0;
                return (
                  <tr key={c.id}>
                    <td>
                      <Link href={`/clients/${c.id}`} style={{ textDecoration:'none' }}>
                        <div className="table__name" style={{ color:'var(--primary)' }}>{c.company_name}</div>
                        <div className="table__sub">{c.database_name}</div>
                      </Link>
                    </td>
                    <td style={{ fontSize:13 }}>{c.admin_username}</td>

                    {/* Clickable displays cell */}
                    <td>
                      <button onClick={() => openEdit(c)}
                        style={{ background:'var(--primary-10)', border:'1px solid var(--primary)', borderRadius:6, padding:'3px 10px', fontSize:13, fontWeight:700, color:'var(--primary)', cursor:'pointer' }}
                        title="Click to edit displays allocation">
                        {c.devices_required}
                      </button>
                    </td>

                    <td style={{ minWidth:140 }}>
                      <div style={{ fontSize:12, marginBottom:4 }}>{c.used_storage_gb} / {c.total_storage_gb} GB</div>
                      <ProgressBar value={pct} size="sm"/>
                    </td>

                    {/* Monthly price */}
                    <td style={{ fontSize:13, fontWeight:600, color:'var(--success)' }}>
                      ₹{Number(c.pricing||0).toLocaleString('en-IN')}
                    </td>

                    <td>
                      <Badge variant={subscriptionColor(d)}>
                        {d < 0 ? 'Expired' : d===0 ? 'Today!' : `${d}d left`}
                      </Badge>
                      <div style={{ fontSize:11, color:'var(--text-muted)', marginTop:3 }}>{fmt.date(c.subscription_end)}</div>
                    </td>
                    <td>
                      <Badge variant={c.is_active?'success':'danger'} dot>
                        {c.is_active?'Active':'Inactive'}
                      </Badge>
                    </td>
                    <td>
                      <div style={{ display:'flex', gap:4, alignItems:'center' }}>
                        {/* Toggle ON/OFF */}
                        <button onClick={() => toggleMut.mutate(c.id)}
                          style={{ padding:'3px 8px', borderRadius:6, fontSize:11, fontWeight:700, cursor:'pointer', border:'1px solid var(--border)',
                            background: c.is_active ? 'var(--warning-10)' : 'var(--success-10)',
                            color: c.is_active ? 'var(--warning)' : 'var(--success)' }}>
                          {c.is_active ? 'OFF' : 'ON'}
                        </button>
                        {/* Edit */}
                        <button title="Edit info" onClick={() => openEdit(c)}
                          style={{ padding:6, borderRadius:6, cursor:'pointer', border:'1px solid var(--border)', background:'white', display:'flex', alignItems:'center' }}>
                          <Edit size={13} color="var(--text-muted)"/>
                        </button>
                        {/* Upgrade Displays */}
                        <button title="Upgrade displays" onClick={() => { setDisplaysModal(c); setAddDisplays('1'); }}
                          style={{ padding:6, borderRadius:6, cursor:'pointer', border:'1px solid var(--border)', background:'white', display:'flex', alignItems:'center' }}>
                          <Monitor size={13} color="var(--primary)"/>
                        </button>
                        {/* Upgrade Storage */}
                        <button title="Upgrade storage" onClick={() => { setStorageModal(c); setAddGb('1'); }}
                          style={{ padding:6, borderRadius:6, cursor:'pointer', border:'1px solid var(--border)', background:'white', display:'flex', alignItems:'center' }}>
                          <HardDrive size={13} color="var(--primary)"/>
                        </button>
                        {/* Renew */}
                        <button title="Renew subscription" onClick={() => { setPlanModal(c); setPlanDays('30'); }}
                          style={{ padding:6, borderRadius:6, cursor:'pointer', border:'1px solid var(--border)', background:'white', display:'flex', alignItems:'center' }}>
                          <Calendar size={13} color="var(--success)"/>
                        </button>
                        {/* Delete */}
                        <button title="Delete client" onClick={() => setDeleteModal(c)}
                          style={{ padding:6, borderRadius:6, cursor:'pointer', border:'1px solid var(--border)', background:'white', display:'flex', alignItems:'center' }}>
                          <Trash2 size={13} color="var(--danger)"/>
                        </button>
                      </div>
                    </td>
                  </tr>
                );
              })}
              {!isLoading && clients.length === 0 && (
                <tr><td colSpan={8}>
                  <div className="empty"><div className="empty__icon">🏢</div><div className="empty__title">No clients yet</div></div>
                </td></tr>
              )}
            </tbody>
          </table>
        </div>
      </Card>

      {/* ── Edit Client Modal — NO pricing field, auto-calculated ── */}
      <Modal open={!!editModal} onClose={() => setEditModal(null)}
        title={`Edit Client — ${editModal?.company_name}`}
        footer={<>
          <Button variant="secondary" onClick={() => setEditModal(null)}>Cancel</Button>
          <Button variant="primary" loading={editMut.isPending}
            onClick={() => editMut.mutate({ id: editModal.id, body: {
              company_name:     editForm.company_name,
              admin_email:      editForm.admin_email,
              contact_phone:    editForm.contact_phone,
              requirement:      editForm.requirement,
              devices_required: Number(editForm.devices_required),
              total_storage_gb: Number(editForm.total_storage_gb) || Number(editForm.devices_required),
            }})}>
            Save Changes
          </Button>
        </>}>
        <div className="form-grid form-grid--2">
          <Field label="Company Name">
            <Input value={editForm.company_name} onChange={e => setEditForm(f=>({...f,company_name:e.target.value}))} />
          </Field>
          <Field label="Admin Email">
            <Input type="email" value={editForm.admin_email} onChange={e => setEditForm(f=>({...f,admin_email:e.target.value}))} />
          </Field>
          <Field label="Contact Phone">
            <Input value={editForm.contact_phone} onChange={e => setEditForm(f=>({...f,contact_phone:e.target.value}))} />
          </Field>
          <Field label="Requirement">
            <Select value={editForm.requirement} onChange={e => setEditForm(f=>({...f,requirement:e.target.value}))}>
              <option value="normal">Normal Dashboard</option>
              <option value="custom">Custom Dashboard</option>
            </Select>
          </Field>

          {/* Devices — changing this auto-recalculates price */}
          {/* Displays — read only, use Upgrade Displays button to change */}
          <div style={{ gridColumn:'1/-1' }}>
            <div style={{ display:'flex', alignItems:'center', gap:16, padding:'14px 16px', background:'var(--bg-main)', borderRadius:'var(--radius-md)', border:'1px solid var(--border)' }}>
              <div style={{ flex:1 }}>
                <div style={{ fontSize:12, color:'var(--text-muted)', fontWeight:600, textTransform:'uppercase', marginBottom:4 }}>Displays Allocated</div>
                <div style={{ fontSize:28, fontWeight:800, color:'var(--primary)' }}>{editDevices}</div>
                <div style={{ fontSize:12, color:'var(--text-muted)', marginTop:2 }}>To change displays — use Upgrade Displays</div>
              </div>
              <div style={{ flex:1 }}>
                <div style={{ fontSize:12, color:'var(--text-muted)', fontWeight:600, textTransform:'uppercase', marginBottom:4 }}>Storage Allocated</div>
                <div style={{ fontSize:28, fontWeight:800, color:'var(--text-heading)' }}>{editClient?.total_storage_gb || 0} GB</div>
                <div style={{ fontSize:12, color:'var(--text-muted)', marginTop:2 }}>Use Upgrade Storage to add more</div>
              </div>
              <div style={{ flex:1 }}>
                <div style={{ fontSize:12, color:'var(--text-muted)', fontWeight:600, textTransform:'uppercase', marginBottom:4 }}>Monthly Price</div>
                <div style={{ fontSize:28, fontWeight:800, color:'var(--success)' }}>₹{editNewPrice.toLocaleString('en-IN')}</div>
                <div style={{ fontSize:12, color:'var(--text-muted)', marginTop:2 }}>{editDevices} × ₹200{editNewExtraGb>0?` + ${editNewExtraGb}GB × ₹300`:''}</div>
              </div>
            </div>
          </div>

          {/* Auto-price preview */}
          <div style={{ background:'var(--primary-10)', borderRadius:'var(--radius-sm)', padding:'12px 14px', fontSize:13 }}>
            <div style={{ fontWeight:700, color:'var(--primary)', marginBottom:8 }}>💰 Pricing Preview</div>
            <div style={{ display:'flex', flexDirection:'column', gap:4 }}>
              <div style={{ display:'flex', justifyContent:'space-between' }}>
                <span>{editDevices} displays × ₹{PRICE_PER_DISPLAY}</span>
                <span style={{ fontWeight:600 }}>₹{(editDevices*PRICE_PER_DISPLAY).toLocaleString('en-IN')}</span>
              </div>
              {editNewExtraGb > 0 && (
                <div style={{ display:'flex', justifyContent:'space-between', color:'var(--warning)' }}>
                  <span>{editNewExtraGb} extra GB × ₹{PRICE_PER_EXTRA_GB}</span>
                  <span style={{ fontWeight:600 }}>₹{(editNewExtraGb*PRICE_PER_EXTRA_GB).toLocaleString('en-IN')}</span>
                </div>
              )}
              <div style={{ borderTop:'1px solid var(--primary)', paddingTop:6, display:'flex', justifyContent:'space-between', fontWeight:800, color:'var(--primary)' }}>
                <span>New total / month</span>
                <span>₹{editNewPrice.toLocaleString('en-IN')}</span>
              </div>
              {editNewPrice !== editOldPrice && (
                <div style={{ fontSize:12, color: editNewPrice > editOldPrice ? 'var(--warning)' : 'var(--success)', marginTop:4 }}>
                  {editNewPrice > editOldPrice ? '▲' : '▼'} Was ₹{editOldPrice.toLocaleString('en-IN')}
                </div>
              )}
            </div>
          </div>
        </div>
      </Modal>

      {/* ── Upgrade Displays Modal ── */}
      <Modal open={!!displaysModal} onClose={() => setDisplaysModal(null)}
        title={`Upgrade Displays — ${displaysModal?.company_name}`} size="sm"
        footer={<>
          <Button variant="secondary" onClick={() => setDisplaysModal(null)}>Cancel</Button>
          <Button variant="primary" loading={displaysMut.isPending}
            onClick={() => displaysMut.mutate({ id: displaysModal.id, additional: addDisplays })}>
            Add Displays
          </Button>
        </>}>

        {/* Current info */}
        <div style={{ display:'flex', gap:12, marginBottom:16 }}>
          <div style={{ flex:1, background:'var(--bg-main)', borderRadius:'var(--radius-sm)', padding:'12px 14px', textAlign:'center' }}>
            <div style={{ fontSize:11, color:'var(--text-muted)', fontWeight:600, textTransform:'uppercase', marginBottom:4 }}>Current</div>
            <div style={{ fontSize:28, fontWeight:800, color:'var(--primary)' }}>{dispCurrentDevices}</div>
            <div style={{ fontSize:11, color:'var(--text-muted)' }}>displays</div>
          </div>
          <div style={{ display:'flex', alignItems:'center', fontSize:20, color:'var(--text-muted)' }}>→</div>
          <div style={{ flex:1, background:'var(--success-10)', borderRadius:'var(--radius-sm)', padding:'12px 14px', textAlign:'center', border:'1px solid var(--success)' }}>
            <div style={{ fontSize:11, color:'var(--success)', fontWeight:600, textTransform:'uppercase', marginBottom:4 }}>After Upgrade</div>
            <div style={{ fontSize:28, fontWeight:800, color:'var(--success)' }}>{dispNewDevices}</div>
            <div style={{ fontSize:11, color:'var(--text-muted)' }}>displays</div>
          </div>
        </div>

        <Field label="Add Displays">
          <div style={{ display:'flex', alignItems:'center', gap:8 }}>
            <Input type="number" min={1} max={500} value={addDisplays}
              onChange={e => setAddDisplays(e.target.value)} style={{ flex:1 }}/>
            <span style={{ fontSize:13, color:'var(--text-muted)', whiteSpace:'nowrap' }}>displays</span>
          </div>
          <div style={{ display:'flex', gap:6, marginTop:8, flexWrap:'wrap' }}>
            {[1,2,3,5,10,20].map(v => (
              <button key={v} type="button" onClick={() => setAddDisplays(String(v))}
                style={{ padding:'3px 10px', borderRadius:99, fontSize:12, fontWeight:600, cursor:'pointer',
                  border:'1px solid var(--border)',
                  background: addDisplays===String(v)?'var(--primary)':'white',
                  color:      addDisplays===String(v)?'white':'var(--text-body)' }}>
                +{v}
              </button>
            ))}
          </div>
        </Field>

        {/* Cost breakdown */}
        {addDisplaysNum > 0 && displaysModal && (
          <div style={{ marginTop:12, background:'var(--success-10)', borderRadius:'var(--radius-sm)', padding:'12px 14px', fontSize:13, border:'1px solid var(--success)' }}>
            <div style={{ fontWeight:700, color:'var(--success)', marginBottom:8 }}>📺 What gets added</div>
            <div style={{ display:'flex', flexDirection:'column', gap:6 }}>
              <div style={{ display:'flex', justifyContent:'space-between' }}>
                <span>+{addDisplaysNum} display{addDisplaysNum>1?'s':''}</span>
                <span style={{ fontWeight:600 }}>✓</span>
              </div>
              <div style={{ display:'flex', justifyContent:'space-between' }}>
                <span>+{addDisplaysNum} GB storage (1 GB per display)</span>
                <span style={{ fontWeight:600 }}>✓</span>
              </div>
              {dispPerGbRate > 0 && (
                <div style={{ display:'flex', justifyContent:'space-between', color:'var(--warning)' }}>
                  <span>+{addDisplaysNum} GB × ₹{Math.round(dispPerGbRate)}/GB</span>
                  <span style={{ fontWeight:600 }}>+₹{dispPriceIncrease.toLocaleString('en-IN')}/mo</span>
                </div>
              )}
              <div style={{ borderTop:'1px solid var(--success)', paddingTop:6, display:'flex', justifyContent:'space-between', fontWeight:800, color:'var(--success)' }}>
                <span>New total / month</span>
                <span>₹{dispNewPrice.toLocaleString('en-IN')}</span>
              </div>
            </div>
          </div>
        )}
      </Modal>

      {/* ── Upgrade Storage Modal — shows cost breakdown ── */}
      <Modal open={!!storageModal} onClose={() => setStorageModal(null)}
        title={`Upgrade Storage — ${storageModal?.company_name}`} size="sm"
        footer={<>
          <Button variant="secondary" onClick={() => setStorageModal(null)}>Cancel</Button>
          <Button variant="primary" loading={storageMut.isPending}
            onClick={() => storageMut.mutate({ id: storageModal.id, gb: addGb })}>
            Add Storage
          </Button>
        </>}>
        <Field label="Add Storage (GB)">
          <div style={{ display:'flex', alignItems:'center', gap:8 }}>
            <Input type="number" min={1} max={500} value={addGb}
              onChange={e => setAddGb(e.target.value)} style={{ flex:1 }} />
            <span style={{ fontSize:13, color:'var(--text-muted)', whiteSpace:'nowrap' }}>GB</span>
          </div>
          <div style={{ display:'flex', gap:6, marginTop:8, flexWrap:'wrap' }}>
            {[1,2,5,10,20,50].map(v => (
              <button key={v} type="button" onClick={() => setAddGb(String(v))}
                style={{ padding:'3px 10px', borderRadius:99, fontSize:12, fontWeight:600, cursor:'pointer',
                  border:'1px solid var(--border)',
                  background: addGb===String(v)?'var(--primary)':'white',
                  color:      addGb===String(v)?'white':'var(--text-body)' }}>
                +{v} GB
              </button>
            ))}
          </div>
        </Field>

        {/* Cost breakdown */}
        {addGbNum > 0 && storageModal && (
          <div style={{ marginTop:12, background:'var(--warning-10)', borderRadius:'var(--radius-sm)', padding:'12px 14px', fontSize:13, border:'1px solid var(--warning)' }}>
            <div style={{ fontWeight:700, color:'var(--warning)', marginBottom:8 }}>💰 Pricing Impact</div>
            <div style={{ display:'flex', flexDirection:'column', gap:4 }}>
              <div style={{ display:'flex', justifyContent:'space-between', color:'var(--text-muted)' }}>
                <span>Current storage: {currentStorage} GB</span>
                <span>₹{oldPrice.toLocaleString('en-IN')}/mo</span>
              </div>
              <div style={{ display:'flex', justifyContent:'space-between' }}>
                <span>+{addGbNum} GB × ₹{Math.round(perGbRate)}/GB</span>
                <span style={{ fontWeight:600, color:'var(--warning)' }}>+₹{Math.round(addedCost).toLocaleString('en-IN')}</span>
              </div>
              <div style={{ borderTop:'1px solid var(--warning)', paddingTop:6, display:'flex', justifyContent:'space-between', fontWeight:800, color:'var(--warning)' }}>
                <span>New total / month</span>
                <span>₹{newPrice.toLocaleString('en-IN')}</span>
              </div>
            </div>
          </div>
        )}

        <div style={{ marginTop:10, fontSize:13, color:'var(--text-muted)' }}>
          Current: {storageModal?.used_storage_gb} / {storageModal?.total_storage_gb} GB used
        </div>
      </Modal>

      {/* Plan Modal */}
      <Modal open={!!planModal} onClose={() => setPlanModal(null)}
        title={`Renew Subscription — ${planModal?.company_name}`} size="sm"
        footer={<>
          <Button variant="secondary" onClick={() => setPlanModal(null)}>Cancel</Button>
          <Button variant="primary" loading={planMut.isPending}
            onClick={() => planMut.mutate({ id: planModal.id, days: planDays })}>
            Renew
          </Button>
        </>}>
        <Field label="Subscription Plan">
          <Select value={planDays} onChange={e => setPlanDays(e.target.value)}>
            <option value="30">Monthly (30 days)</option>
            <option value="90">Quarterly (90 days)</option>
            <option value="180">Half-Yearly (180 days)</option>
            <option value="365">Yearly (365 days)</option>
          </Select>
        </Field>
        <div style={{ marginTop:10, fontSize:13, color:'var(--text-muted)' }}>
          Current end: {fmt.date(planModal?.subscription_end)}
        </div>
      </Modal>

      <ConfirmModal open={!!deleteModal} onClose={() => setDeleteModal(null)}
        title="Delete Client"
        message={`Permanently delete "${deleteModal?.company_name}"? All data will be lost.`}
        loading={deleteMut.isPending}
        onConfirm={() => deleteMut.mutate(deleteModal.id)} />
    </div>
  );
}
'use client';
// src/app/(superadmin)/clients/new/page.js
import { useState }           from 'react';
import { useRouter }           from 'next/navigation';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { createClient }        from '../../../../lib/api';
import { useToast }            from '../../../../components/ui/Toast';
import Card                    from '../../../../components/ui/Card';
import Button                  from '../../../../components/ui/Button';
import { Field, Input, Select } from '../../../../components/ui/Input';
import Toggle                  from '../../../../components/ui/Toggle';
import { ArrowLeft }           from 'lucide-react';
import Link                    from 'next/link';

const PERMS = [
  { key:'perm_delete_content',   label:'Delete / Add Content' },
  { key:'perm_create_lines',     label:'Create Production Lines' },
  { key:'perm_assign_displays',  label:'Assign Displays' },
  { key:'perm_upload_files',     label:'Upload / Delete Files' },
  { key:'perm_create_users',     label:'Create User IDs' },
];

export default function NewClientPage() {
  const router = useRouter();
  const toast  = useToast();
  const qc     = useQueryClient();

  const [form, setForm] = useState({
    company_name:'', admin_username:'', admin_password:'', admin_email:'',
    contact_phone:'', requirement:'normal',
    devices_required: 1,
    subscription_days: 365,
  });

  // Custom pricing — SA types their own price per GB
  const [pricePerGb, setPricePerGb] = useState('');

  const [perms, setPerms] = useState({
    perm_delete_content:true, perm_create_lines:true,
    perm_assign_displays:true, perm_upload_files:true, perm_create_users:true,
  });
  const [errors, setErrors] = useState({});

  const devices        = Number(form.devices_required) || 0;
  // Storage = 1 GB per display, read only
  const totalStorage   = devices;
  // Price = SA's custom price per GB × total storage GB
  const pricePerGbNum  = Number(pricePerGb) || 0;
  const autoPrice      = pricePerGbNum * totalStorage;

  const mut = useMutation({
    mutationFn: createClient,
    onSuccess: () => {
      qc.invalidateQueries({ queryKey:['clients'] });
      toast('Client created!');
      router.push('/clients');
    },
    onError: (e) => toast(e.message, 'danger'),
  });

  const set = (k) => (e) => setForm(f => ({ ...f, [k]: e.target.value }));

  const validate = () => {
    const e = {};
    if (!form.company_name.trim())      e.company_name   = 'Required';
    if (form.admin_username.length < 3) e.admin_username = 'Min 3 characters';
    if (form.admin_password.length < 8) e.admin_password = 'Min 8 characters';
    if (devices < 1)                    e.devices_required = 'Min 1 display';
    if (!pricePerGbNum || pricePerGbNum <= 0) e.price = 'Enter price per GB';
    setErrors(e);
    return Object.keys(e).length === 0;
  };

  const handleSubmit = (e) => {
    e.preventDefault();
    if (!validate()) return;
    mut.mutate({
      ...form,
      pricing:           autoPrice,
      devices_required:  devices,
      total_storage_gb:  totalStorage,
      subscription_days: Number(form.subscription_days),
      permissions:       perms,
    });
  };

  return (
    <div>
      <div className="page-header">
        <div style={{ display:'flex', alignItems:'center', gap:10 }}>
          <Link href="/clients"><Button variant="ghost" size="sm"><ArrowLeft size={16}/></Button></Link>
          <div>
            <h2>Create New Client</h2>
            <p>Set up a new client company with their admin account</p>
          </div>
        </div>
      </div>

      <form onSubmit={handleSubmit}>
        <div style={{ display:'flex', flexDirection:'column', gap:20 }}>

          {/* Company Info */}
          <Card title="Company Information">
            <div className="form-grid form-grid--2">
              <Field label="Company Name *" error={errors.company_name}>
                <Input placeholder="e.g. ABC Manufacturing"
                  value={form.company_name} onChange={set('company_name')} error={errors.company_name}/>
              </Field>
              <Field label="Contact Phone">
                <Input placeholder="+91 98765 43210"
                  value={form.contact_phone} onChange={set('contact_phone')}/>
              </Field>
              <Field label="Requirement">
                <Select value={form.requirement} onChange={set('requirement')}>
                  <option value="normal">Normal Dashboard</option>
                  <option value="custom">Custom Dashboard</option>
                </Select>
              </Field>
              <Field label="Admin Email">
                <Input type="email" placeholder="admin@company.com"
                  value={form.admin_email} onChange={set('admin_email')}/>
              </Field>
            </div>
          </Card>

          {/* Admin Credentials */}
          <Card title="Admin Login Credentials">
            <div className="form-grid form-grid--2">
              <Field label="Admin Username *" error={errors.admin_username}>
                <Input placeholder="e.g. admin_abc"
                  value={form.admin_username} onChange={set('admin_username')} error={errors.admin_username}/>
              </Field>
              <Field label="Admin Password *" error={errors.admin_password}>
                <Input type="password" placeholder="Min 8 characters"
                  value={form.admin_password} onChange={set('admin_password')} error={errors.admin_password}/>
              </Field>
            </div>
          </Card>

          {/* Storage & Devices */}
          <Card title="Storage & Devices">
            <div className="form-grid form-grid--2">

              {/* Number of displays */}
              <Field label="Number of Displays *" hint="1 GB storage auto-assigned per display" error={errors.devices_required}>
                <Input type="number" min={1} max={500}
                  value={form.devices_required}
                  onChange={e => setForm(f => ({ ...f, devices_required: e.target.value }))}
                  error={errors.devices_required}/>
              </Field>

              {/* Total storage — READ ONLY, auto = 1 GB per display */}
              <Field label="Total Storage (GB)" hint="Auto-set: 1 GB per display — read only">
                <div style={{
                  padding:'10px 14px',
                  background:'var(--bg-main)',
                  borderRadius:'var(--radius-sm)',
                  border:'1px solid var(--border)',
                  fontSize:15, fontWeight:700,
                  color:'var(--text-heading)',
                  display:'flex', alignItems:'center', justifyContent:'space-between',
                }}>
                  <span>{totalStorage} GB</span>
                  <span style={{ fontSize:12, color:'var(--text-muted)', fontWeight:400 }}>
                    {devices} display{devices !== 1 ? 's' : ''} × 1 GB
                  </span>
                </div>
              </Field>

              {/* Custom price per GB */}
              <Field label="Price per GB / month (₹) *"
                hint="SA sets custom price — e.g. ₹200 for 2 GB = ₹400/month"
                error={errors.price}>
                <div style={{ display:'flex', alignItems:'center', gap:8 }}>
                  <span style={{ fontSize:16, color:'var(--text-muted)', fontWeight:600 }}>₹</span>
                  <Input
                    type="number" min={1} placeholder="e.g. 200"
                    value={pricePerGb}
                    onChange={e => setPricePerGb(e.target.value)}
                    error={errors.price}
                    style={{ flex:1 }}/>
                  <span style={{ fontSize:13, color:'var(--text-muted)', whiteSpace:'nowrap' }}>/ GB / month</span>
                </div>
                {/* Quick price presets */}
                <div style={{ display:'flex', gap:6, marginTop:8, flexWrap:'wrap' }}>
                  {[100, 150, 200, 250, 300, 500].map(v => (
                    <button key={v} type="button"
                      onClick={() => setPricePerGb(String(v))}
                      style={{
                        padding:'3px 10px', borderRadius:99, fontSize:12, fontWeight:600, cursor:'pointer',
                        border:'1px solid var(--border)',
                        background: pricePerGb === String(v) ? 'var(--primary)' : 'white',
                        color:      pricePerGb === String(v) ? 'white' : 'var(--text-body)',
                      }}>
                      ₹{v}
                    </button>
                  ))}
                </div>
              </Field>

              {/* Subscription plan */}
              <Field label="Subscription Plan">
                <Select value={form.subscription_days} onChange={set('subscription_days')}>
                  <option value="30">Monthly (30 days)</option>
                  <option value="90">Quarterly (90 days)</option>
                  <option value="180">Half-Yearly (180 days)</option>
                  <option value="365">Yearly (365 days)</option>
                </Select>
              </Field>

              {/* Live pricing breakdown — full width */}
              {pricePerGbNum > 0 && devices > 0 && (
                <div style={{ gridColumn:'1/-1', background:'var(--primary-10)', padding:'16px 18px', borderRadius:'var(--radius-md)', border:'1px solid var(--primary)' }}>
                  <div style={{ fontWeight:700, fontSize:14, color:'var(--primary)', marginBottom:12 }}>
                    💰 Monthly Pricing Breakdown
                  </div>
                  <div style={{ display:'flex', flexDirection:'column', gap:8, fontSize:13 }}>
                    <div style={{ display:'flex', justifyContent:'space-between', alignItems:'center' }}>
                      <span style={{ color:'var(--text-body)' }}>
                        {totalStorage} GB × ₹{pricePerGbNum}/GB
                      </span>
                      <span style={{ fontWeight:700 }}>₹{autoPrice.toLocaleString('en-IN')}</span>
                    </div>
                    <div style={{ display:'flex', justifyContent:'space-between', alignItems:'center', color:'var(--text-muted)', fontSize:12 }}>
                      <span>{devices} display{devices!==1?'s':''} → {totalStorage} GB storage</span>
                    </div>
                    <div style={{
                      borderTop:'1px solid var(--primary)', paddingTop:10, marginTop:4,
                      display:'flex', justifyContent:'space-between', alignItems:'center',
                    }}>
                      <span style={{ fontWeight:800, fontSize:16, color:'var(--primary)' }}>Total / month</span>
                      <span style={{ fontWeight:800, fontSize:22, color:'var(--primary)' }}>
                        ₹{autoPrice.toLocaleString('en-IN')}
                      </span>
                    </div>
                  </div>
                </div>
              )}
            </div>
          </Card>

          {/* Permissions */}
          <Card title="Permissions" subtitle="What this client admin can do">
            <div style={{ display:'flex', flexDirection:'column', gap:16 }}>
              {PERMS.map(({ key, label }) => (
                <Toggle key={key} checked={perms[key]}
                  onChange={v => setPerms(p => ({...p,[key]:v}))} label={label}/>
              ))}
            </div>
          </Card>

          <div style={{ display:'flex', gap:12, justifyContent:'flex-end', paddingBottom:40 }}>
            <Link href="/clients"><Button variant="secondary">Cancel</Button></Link>
            <Button variant="primary" type="submit" loading={mut.isPending}>
              {autoPrice > 0
                ? `Create Client — ₹${autoPrice.toLocaleString('en-IN')}/mo`
                : 'Create Client'}
            </Button>
          </div>
        </div>
      </form>
    </div>
  );
}
// loading.js — skeleton shown while page data loads
export default function Loading() {
  return (
    <div>
      <div style={{display:'flex',justifyContent:'space-between',alignItems:'center',marginBottom:24}}>
        <div><div className="skeleton" style={{width:200,height:28,marginBottom:8}} /><div className="skeleton" style={{width:140,height:16}} /></div>
        <div className="skeleton" style={{width:120,height:40}} />
      </div>
      <div style={{display:'grid',gridTemplateColumns:'repeat(auto-fit,minmax(200px,1fr))',gap:16,marginBottom:24}}>
        {[...Array(4)].map((_,i)=><div key={i} className="skeleton" style={{height:100,borderRadius:20}} />)}
      </div>
      <div className="skeleton" style={{height:300,borderRadius:20}} />
    </div>
  );
}
'use client';
// src/app/(superadmin)/clients/page.js
import { useState } from 'react';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { getClients, deleteClient, toggleClientStatus, upgradeStorage,
         changeSubscription, updateClient, upgradeDisplays } from '../../../lib/api';
import { fmt, daysLeft, subscriptionColor } from '../../../lib/utils';
import Card     from '../../../components/ui/Card';
import Badge    from '../../../components/ui/Badge';
import Button   from '../../../components/ui/Button';
import Modal    from '../../../components/ui/Modal';
import ConfirmModal from '../../../components/ui/ConfirmModal';
import ProgressBar  from '../../../components/ui/ProgressBar';
import { Field, Input, Select } from '../../../components/ui/Input';
import { useToast } from '../../../components/ui/Toast';
import { Plus, Trash2, HardDrive, Calendar, AlertTriangle, Edit, Monitor } from 'lucide-react';
import Link from 'next/link';

const PRICE_PER_DISPLAY  = 200;
const PRICE_PER_EXTRA_GB = 300;

const calcPrice = (devices, totalStorage) => {
  const base  = devices * PRICE_PER_DISPLAY;
  const extra = Math.max(0, totalStorage - devices) * PRICE_PER_EXTRA_GB;
  return base + extra;
};

export default function ClientsPage() {
  const toast = useToast();
  const qc    = useQueryClient();
  const inv   = () => qc.invalidateQueries({ queryKey: ['clients'] });

  const { data, isLoading } = useQuery({ queryKey: ['clients'], queryFn: getClients });
  const clients = data?.clients || [];

  // Modals
  const [storageModal, setStorageModal] = useState(null);
  const [planModal,    setPlanModal]    = useState(null);
  const [deleteModal,  setDeleteModal]  = useState(null);
  const [editModal,    setEditModal]    = useState(null);

  // Storage modal state
  const [addGb,       setAddGb]       = useState('1');
  const [planDays,    setPlanDays]    = useState('30');
  // Displays upgrade modal
  const [displaysModal, setDisplaysModal] = useState(null);
  const [addDisplays,   setAddDisplays]   = useState('1');

  // Displays upgrade derived values
  const addDisplaysNum     = Number(addDisplays) || 0;
  const dispClient         = displaysModal;
  const dispCurrentDevices = dispClient?.devices_required || 0;
  const dispCurrentStorage = dispClient?.total_storage_gb || 0;
  const dispCurrentPrice   = Number(dispClient?.pricing || 0);
  const dispPerGbRate      = dispCurrentStorage > 0 ? dispCurrentPrice / dispCurrentStorage : 0;
  const dispNewDevices     = dispCurrentDevices + addDisplaysNum;
  const dispNewStorage     = dispCurrentStorage + addDisplaysNum;
  const dispNewPrice       = Math.round(dispPerGbRate * dispNewStorage);
  const dispPriceIncrease  = dispNewPrice - dispCurrentPrice;

  // Edit modal state
  const [editForm, setEditForm] = useState({
    company_name:'', admin_email:'', contact_phone:'',
    requirement:'normal', devices_required:0, total_storage_gb:0,
  });

  const openEdit = (c) => {
    setEditForm({
      company_name:     c.company_name     || '',
      admin_email:      c.admin_email      || '',
      contact_phone:    c.contact_phone    || '',
      requirement:      c.requirement      || 'normal',
      devices_required: c.devices_required ?? 0,
      total_storage_gb: c.total_storage_gb ?? 0,
    });
    setEditModal(c);
  };

  // Derived pricing for edit modal — storage syncs instantly with devices
  const editDevices    = Number(editForm.devices_required) || 0;
  const editStorage    = Number(editForm.total_storage_gb) || editDevices;
  const editClient     = editModal;
  const editNewExtraGb = Math.max(0, editStorage - editDevices);
  const editNewPrice   = (editDevices * PRICE_PER_DISPLAY) + (editNewExtraGb * PRICE_PER_EXTRA_GB);
  const editOldPrice   = editClient ? Number(editClient.pricing || 0) : 0;

  // Storage upgrade pricing
  // Use existing price-per-GB rate from client (pricing / total_storage_gb)
  const addGbNum        = Number(addGb) || 0;
  const storageClient   = storageModal;
  const currentStorage  = storageClient?.total_storage_gb || 0;
  const oldPrice        = Number(storageClient?.pricing || 0);
  // Derive per-GB rate from current pricing
  const perGbRate       = currentStorage > 0 ? oldPrice / currentStorage : 0;
  const addedCost       = perGbRate * addGbNum;
  const newPrice        = oldPrice + addedCost;

  // Mutations
  const deleteMut = useMutation({
    mutationFn: (id) => deleteClient(id),
    onSuccess: () => { inv(); setDeleteModal(null); toast('Client deleted'); },
    onError:   (e) => toast(e.message, 'danger'),
  });
  const toggleMut = useMutation({
    mutationFn: (id) => toggleClientStatus(id),
    onSuccess: inv,
    onError:   (e) => toast(e.message, 'danger'),
  });
  const storageMut = useMutation({
    mutationFn: ({ id, gb }) => upgradeStorage(id, { additional_gb: Number(gb) }),
    onSuccess: () => { inv(); setStorageModal(null); toast('Storage upgraded!'); },
    onError:   (e) => toast(e.message, 'danger'),
  });
  const planMut = useMutation({
    mutationFn: ({ id, days }) => changeSubscription(id, { days: Number(days) }),
    onSuccess: () => { inv(); setPlanModal(null); toast('Subscription renewed!'); },
    onError:   (e) => toast(e.message, 'danger'),
  });
  const displaysMut = useMutation({
    mutationFn: ({ id, additional }) => upgradeDisplays(id, { additional_displays: Number(additional) }),
    onSuccess: () => { inv(); setDisplaysModal(null); toast('Displays upgraded!'); },
    onError:   (e) => toast(e.message, 'danger'),
  });

  const editMut = useMutation({
    mutationFn: ({ id, body }) => updateClient(id, body),
    onSuccess: () => { inv(); setEditModal(null); toast('Client updated!'); },
    onError:   (e) => toast(e.message, 'danger'),
  });

  const expiring = clients.filter(c => {
    const d = daysLeft(c.subscription_end);
    return d >= 0 && d <= 7 && c.is_active;
  });

  return (
    <div>
      <div className="page-header">
        <div>
          <h2>Clients</h2>
          <p>{clients.length} total · {clients.filter(c=>c.is_active).length} active</p>
        </div>
        <Link href="/clients/new">
          <Button variant="primary"><Plus size={16}/>New Client</Button>
        </Link>
      </div>

      {/* Expiry Warning */}
      {expiring.length > 0 && (
        <div style={{ background:'var(--warning-10)', border:'1px solid var(--warning)', borderRadius:'var(--radius-md)', padding:'14px 18px', marginBottom:20, display:'flex', alignItems:'flex-start', gap:12 }}>
          <AlertTriangle size={20} color="var(--warning)" style={{ flexShrink:0, marginTop:2 }}/>
          <div>
            <div style={{ fontWeight:700, color:'var(--warning)', marginBottom:6 }}>
              ⚠️ {expiring.length} subscription{expiring.length>1?'s':''} expiring within 7 days
            </div>
            <div style={{ display:'flex', flexWrap:'wrap', gap:8 }}>
              {expiring.map(c => {
                const d = daysLeft(c.subscription_end);
                return (
                  <div key={c.id} style={{ display:'flex', alignItems:'center', gap:8, padding:'4px 10px', background:'white', borderRadius:99, fontSize:13 }}>
                    <span style={{ fontWeight:600 }}>{c.company_name}</span>
                    <Badge variant={d<=2?'danger':'warning'}>{d===0?'Today!':`${d}d left`}</Badge>
                    <button onClick={() => { setPlanModal(c); setPlanDays('30'); }}
                      style={{ fontSize:11, color:'var(--primary)', fontWeight:700, background:'none', border:'none', cursor:'pointer' }}>
                      Renew →
                    </button>
                  </div>
                );
              })}
            </div>
          </div>
        </div>
      )}

      <Card>
        <div className="table-wrap">
          <table className="table">
            <thead>
              <tr>
                <th>Company</th><th>Admin</th>
                <th title="Click to edit displays">Displays</th>
                <th>Storage</th><th>Monthly</th>
                <th>Subscription</th><th>Status</th><th>Actions</th>
              </tr>
            </thead>
            <tbody>
              {isLoading && [...Array(3)].map((_,i) => (
                <tr key={i}><td colSpan={8}><div className="skeleton" style={{ height:20 }}/></td></tr>
              ))}
              {clients.map(c => {
                const d   = daysLeft(c.subscription_end);
                const pct = c.total_storage_gb ? Math.round((c.used_storage_gb / c.total_storage_gb) * 100) : 0;
                return (
                  <tr key={c.id}>
                    <td>
                      <Link href={`/clients/${c.id}`} style={{ textDecoration:'none' }}>
                        <div className="table__name" style={{ color:'var(--primary)' }}>{c.company_name}</div>
                        <div className="table__sub">{c.database_name}</div>
                      </Link>
                    </td>
                    <td style={{ fontSize:13 }}>{c.admin_username}</td>

                    {/* Clickable displays cell */}
                    <td>
                      <button onClick={() => openEdit(c)}
                        style={{ background:'var(--primary-10)', border:'1px solid var(--primary)', borderRadius:6, padding:'3px 10px', fontSize:13, fontWeight:700, color:'var(--primary)', cursor:'pointer' }}
                        title="Click to edit displays allocation">
                        {c.devices_required}
                      </button>
                    </td>

                    <td style={{ minWidth:140 }}>
                      <div style={{ fontSize:12, marginBottom:4 }}>{c.used_storage_gb} / {c.total_storage_gb} GB</div>
                      <ProgressBar value={pct} size="sm"/>
                    </td>

                    {/* Monthly price */}
                    <td style={{ fontSize:13, fontWeight:600, color:'var(--success)' }}>
                      ₹{Number(c.pricing||0).toLocaleString('en-IN')}
                    </td>

                    <td>
                      <Badge variant={subscriptionColor(d)}>
                        {d < 0 ? 'Expired' : d===0 ? 'Today!' : `${d}d left`}
                      </Badge>
                      <div style={{ fontSize:11, color:'var(--text-muted)', marginTop:3 }}>{fmt.date(c.subscription_end)}</div>
                    </td>
                    <td>
                      <Badge variant={c.is_active?'success':'danger'} dot>
                        {c.is_active?'Active':'Inactive'}
                      </Badge>
                    </td>
                    <td>
                      <div style={{ display:'flex', gap:4, alignItems:'center' }}>
                        {/* Toggle ON/OFF */}
                        <button onClick={() => toggleMut.mutate(c.id)}
                          style={{ padding:'3px 8px', borderRadius:6, fontSize:11, fontWeight:700, cursor:'pointer', border:'1px solid var(--border)',
                            background: c.is_active ? 'var(--warning-10)' : 'var(--success-10)',
                            color: c.is_active ? 'var(--warning)' : 'var(--success)' }}>
                          {c.is_active ? 'OFF' : 'ON'}
                        </button>
                        {/* Edit */}
                        <button title="Edit info" onClick={() => openEdit(c)}
                          style={{ padding:6, borderRadius:6, cursor:'pointer', border:'1px solid var(--border)', background:'white', display:'flex', alignItems:'center' }}>
                          <Edit size={13} color="var(--text-muted)"/>
                        </button>
                        {/* Upgrade Displays */}
                        <button title="Upgrade displays" onClick={() => { setDisplaysModal(c); setAddDisplays('1'); }}
                          style={{ padding:6, borderRadius:6, cursor:'pointer', border:'1px solid var(--border)', background:'white', display:'flex', alignItems:'center' }}>
                          <Monitor size={13} color="var(--primary)"/>
                        </button>
                        {/* Upgrade Storage */}
                        <button title="Upgrade storage" onClick={() => { setStorageModal(c); setAddGb('1'); }}
                          style={{ padding:6, borderRadius:6, cursor:'pointer', border:'1px solid var(--border)', background:'white', display:'flex', alignItems:'center' }}>
                          <HardDrive size={13} color="var(--primary)"/>
                        </button>
                        {/* Renew */}
                        <button title="Renew subscription" onClick={() => { setPlanModal(c); setPlanDays('30'); }}
                          style={{ padding:6, borderRadius:6, cursor:'pointer', border:'1px solid var(--border)', background:'white', display:'flex', alignItems:'center' }}>
                          <Calendar size={13} color="var(--success)"/>
                        </button>
                        {/* Delete */}
                        <button title="Delete client" onClick={() => setDeleteModal(c)}
                          style={{ padding:6, borderRadius:6, cursor:'pointer', border:'1px solid var(--border)', background:'white', display:'flex', alignItems:'center' }}>
                          <Trash2 size={13} color="var(--danger)"/>
                        </button>
                      </div>
                    </td>
                  </tr>
                );
              })}
              {!isLoading && clients.length === 0 && (
                <tr><td colSpan={8}>
                  <div className="empty"><div className="empty__icon">🏢</div><div className="empty__title">No clients yet</div></div>
                </td></tr>
              )}
            </tbody>
          </table>
        </div>
      </Card>

      {/* ── Edit Client Modal — NO pricing field, auto-calculated ── */}
      <Modal open={!!editModal} onClose={() => setEditModal(null)}
        title={`Edit Client — ${editModal?.company_name}`}
        footer={<>
          <Button variant="secondary" onClick={() => setEditModal(null)}>Cancel</Button>
          <Button variant="primary" loading={editMut.isPending}
            onClick={() => editMut.mutate({ id: editModal.id, body: {
              company_name:     editForm.company_name,
              admin_email:      editForm.admin_email,
              contact_phone:    editForm.contact_phone,
              requirement:      editForm.requirement,
              devices_required: Number(editForm.devices_required),
              total_storage_gb: Number(editForm.total_storage_gb) || Number(editForm.devices_required),
            }})}>
            Save Changes
          </Button>
        </>}>
        <div className="form-grid form-grid--2">
          <Field label="Company Name">
            <Input value={editForm.company_name} onChange={e => setEditForm(f=>({...f,company_name:e.target.value}))} />
          </Field>
          <Field label="Admin Email">
            <Input type="email" value={editForm.admin_email} onChange={e => setEditForm(f=>({...f,admin_email:e.target.value}))} />
          </Field>
          <Field label="Contact Phone">
            <Input value={editForm.contact_phone} onChange={e => setEditForm(f=>({...f,contact_phone:e.target.value}))} />
          </Field>
          <Field label="Requirement">
            <Select value={editForm.requirement} onChange={e => setEditForm(f=>({...f,requirement:e.target.value}))}>
              <option value="normal">Normal Dashboard</option>
              <option value="custom">Custom Dashboard</option>
            </Select>
          </Field>

          {/* Devices — changing this auto-recalculates price */}
          {/* Displays — read only, use Upgrade Displays button to change */}
          <div style={{ gridColumn:'1/-1' }}>
            <div style={{ display:'flex', alignItems:'center', gap:16, padding:'14px 16px', background:'var(--bg-main)', borderRadius:'var(--radius-md)', border:'1px solid var(--border)' }}>
              <div style={{ flex:1 }}>
                <div style={{ fontSize:12, color:'var(--text-muted)', fontWeight:600, textTransform:'uppercase', marginBottom:4 }}>Displays Allocated</div>
                <div style={{ fontSize:28, fontWeight:800, color:'var(--primary)' }}>{editDevices}</div>
                <div style={{ fontSize:12, color:'var(--text-muted)', marginTop:2 }}>To change displays — use Upgrade Displays</div>
              </div>
              <div style={{ flex:1 }}>
                <div style={{ fontSize:12, color:'var(--text-muted)', fontWeight:600, textTransform:'uppercase', marginBottom:4 }}>Storage Allocated</div>
                <div style={{ fontSize:28, fontWeight:800, color:'var(--text-heading)' }}>{editClient?.total_storage_gb || 0} GB</div>
                <div style={{ fontSize:12, color:'var(--text-muted)', marginTop:2 }}>Use Upgrade Storage to add more</div>
              </div>
              <div style={{ flex:1 }}>
                <div style={{ fontSize:12, color:'var(--text-muted)', fontWeight:600, textTransform:'uppercase', marginBottom:4 }}>Monthly Price</div>
                <div style={{ fontSize:28, fontWeight:800, color:'var(--success)' }}>₹{editNewPrice.toLocaleString('en-IN')}</div>
                <div style={{ fontSize:12, color:'var(--text-muted)', marginTop:2 }}>{editDevices} × ₹200{editNewExtraGb>0?` + ${editNewExtraGb}GB × ₹300`:''}</div>
              </div>
            </div>
          </div>

          {/* Auto-price preview */}
          <div style={{ background:'var(--primary-10)', borderRadius:'var(--radius-sm)', padding:'12px 14px', fontSize:13 }}>
            <div style={{ fontWeight:700, color:'var(--primary)', marginBottom:8 }}>💰 Pricing Preview</div>
            <div style={{ display:'flex', flexDirection:'column', gap:4 }}>
              <div style={{ display:'flex', justifyContent:'space-between' }}>
                <span>{editDevices} displays × ₹{PRICE_PER_DISPLAY}</span>
                <span style={{ fontWeight:600 }}>₹{(editDevices*PRICE_PER_DISPLAY).toLocaleString('en-IN')}</span>
              </div>
              {editNewExtraGb > 0 && (
                <div style={{ display:'flex', justifyContent:'space-between', color:'var(--warning)' }}>
                  <span>{editNewExtraGb} extra GB × ₹{PRICE_PER_EXTRA_GB}</span>
                  <span style={{ fontWeight:600 }}>₹{(editNewExtraGb*PRICE_PER_EXTRA_GB).toLocaleString('en-IN')}</span>
                </div>
              )}
              <div style={{ borderTop:'1px solid var(--primary)', paddingTop:6, display:'flex', justifyContent:'space-between', fontWeight:800, color:'var(--primary)' }}>
                <span>New total / month</span>
                <span>₹{editNewPrice.toLocaleString('en-IN')}</span>
              </div>
              {editNewPrice !== editOldPrice && (
                <div style={{ fontSize:12, color: editNewPrice > editOldPrice ? 'var(--warning)' : 'var(--success)', marginTop:4 }}>
                  {editNewPrice > editOldPrice ? '▲' : '▼'} Was ₹{editOldPrice.toLocaleString('en-IN')}
                </div>
              )}
            </div>
          </div>
        </div>
      </Modal>

      {/* ── Upgrade Displays Modal ── */}
      <Modal open={!!displaysModal} onClose={() => setDisplaysModal(null)}
        title={`Upgrade Displays — ${displaysModal?.company_name}`} size="sm"
        footer={<>
          <Button variant="secondary" onClick={() => setDisplaysModal(null)}>Cancel</Button>
          <Button variant="primary" loading={displaysMut.isPending}
            onClick={() => displaysMut.mutate({ id: displaysModal.id, additional: addDisplays })}>
            Add Displays
          </Button>
        </>}>

        {/* Current info */}
        <div style={{ display:'flex', gap:12, marginBottom:16 }}>
          <div style={{ flex:1, background:'var(--bg-main)', borderRadius:'var(--radius-sm)', padding:'12px 14px', textAlign:'center' }}>
            <div style={{ fontSize:11, color:'var(--text-muted)', fontWeight:600, textTransform:'uppercase', marginBottom:4 }}>Current</div>
            <div style={{ fontSize:28, fontWeight:800, color:'var(--primary)' }}>{dispCurrentDevices}</div>
            <div style={{ fontSize:11, color:'var(--text-muted)' }}>displays</div>
          </div>
          <div style={{ display:'flex', alignItems:'center', fontSize:20, color:'var(--text-muted)' }}>→</div>
          <div style={{ flex:1, background:'var(--success-10)', borderRadius:'var(--radius-sm)', padding:'12px 14px', textAlign:'center', border:'1px solid var(--success)' }}>
            <div style={{ fontSize:11, color:'var(--success)', fontWeight:600, textTransform:'uppercase', marginBottom:4 }}>After Upgrade</div>
            <div style={{ fontSize:28, fontWeight:800, color:'var(--success)' }}>{dispNewDevices}</div>
            <div style={{ fontSize:11, color:'var(--text-muted)' }}>displays</div>
          </div>
        </div>

        <Field label="Add Displays">
          <div style={{ display:'flex', alignItems:'center', gap:8 }}>
            <Input type="number" min={1} max={500} value={addDisplays}
              onChange={e => setAddDisplays(e.target.value)} style={{ flex:1 }}/>
            <span style={{ fontSize:13, color:'var(--text-muted)', whiteSpace:'nowrap' }}>displays</span>
          </div>
          <div style={{ display:'flex', gap:6, marginTop:8, flexWrap:'wrap' }}>
            {[1,2,3,5,10,20].map(v => (
              <button key={v} type="button" onClick={() => setAddDisplays(String(v))}
                style={{ padding:'3px 10px', borderRadius:99, fontSize:12, fontWeight:600, cursor:'pointer',
                  border:'1px solid var(--border)',
                  background: addDisplays===String(v)?'var(--primary)':'white',
                  color:      addDisplays===String(v)?'white':'var(--text-body)' }}>
                +{v}
              </button>
            ))}
          </div>
        </Field>

        {/* Cost breakdown */}
        {addDisplaysNum > 0 && displaysModal && (
          <div style={{ marginTop:12, background:'var(--success-10)', borderRadius:'var(--radius-sm)', padding:'12px 14px', fontSize:13, border:'1px solid var(--success)' }}>
            <div style={{ fontWeight:700, color:'var(--success)', marginBottom:8 }}>📺 What gets added</div>
            <div style={{ display:'flex', flexDirection:'column', gap:6 }}>
              <div style={{ display:'flex', justifyContent:'space-between' }}>
                <span>+{addDisplaysNum} display{addDisplaysNum>1?'s':''}</span>
                <span style={{ fontWeight:600 }}>✓</span>
              </div>
              <div style={{ display:'flex', justifyContent:'space-between' }}>
                <span>+{addDisplaysNum} GB storage (1 GB per display)</span>
                <span style={{ fontWeight:600 }}>✓</span>
              </div>
              {dispPerGbRate > 0 && (
                <div style={{ display:'flex', justifyContent:'space-between', color:'var(--warning)' }}>
                  <span>+{addDisplaysNum} GB × ₹{Math.round(dispPerGbRate)}/GB</span>
                  <span style={{ fontWeight:600 }}>+₹{dispPriceIncrease.toLocaleString('en-IN')}/mo</span>
                </div>
              )}
              <div style={{ borderTop:'1px solid var(--success)', paddingTop:6, display:'flex', justifyContent:'space-between', fontWeight:800, color:'var(--success)' }}>
                <span>New total / month</span>
                <span>₹{dispNewPrice.toLocaleString('en-IN')}</span>
              </div>
            </div>
          </div>
        )}
      </Modal>

      {/* ── Upgrade Storage Modal — shows cost breakdown ── */}
      <Modal open={!!storageModal} onClose={() => setStorageModal(null)}
        title={`Upgrade Storage — ${storageModal?.company_name}`} size="sm"
        footer={<>
          <Button variant="secondary" onClick={() => setStorageModal(null)}>Cancel</Button>
          <Button variant="primary" loading={storageMut.isPending}
            onClick={() => storageMut.mutate({ id: storageModal.id, gb: addGb })}>
            Add Storage
          </Button>
        </>}>
        <Field label="Add Storage (GB)">
          <div style={{ display:'flex', alignItems:'center', gap:8 }}>
            <Input type="number" min={1} max={500} value={addGb}
              onChange={e => setAddGb(e.target.value)} style={{ flex:1 }} />
            <span style={{ fontSize:13, color:'var(--text-muted)', whiteSpace:'nowrap' }}>GB</span>
          </div>
          <div style={{ display:'flex', gap:6, marginTop:8, flexWrap:'wrap' }}>
            {[1,2,5,10,20,50].map(v => (
              <button key={v} type="button" onClick={() => setAddGb(String(v))}
                style={{ padding:'3px 10px', borderRadius:99, fontSize:12, fontWeight:600, cursor:'pointer',
                  border:'1px solid var(--border)',
                  background: addGb===String(v)?'var(--primary)':'white',
                  color:      addGb===String(v)?'white':'var(--text-body)' }}>
                +{v} GB
              </button>
            ))}
          </div>
        </Field>

        {/* Cost breakdown */}
        {addGbNum > 0 && storageModal && (
          <div style={{ marginTop:12, background:'var(--warning-10)', borderRadius:'var(--radius-sm)', padding:'12px 14px', fontSize:13, border:'1px solid var(--warning)' }}>
            <div style={{ fontWeight:700, color:'var(--warning)', marginBottom:8 }}>💰 Pricing Impact</div>
            <div style={{ display:'flex', flexDirection:'column', gap:4 }}>
              <div style={{ display:'flex', justifyContent:'space-between', color:'var(--text-muted)' }}>
                <span>Current storage: {currentStorage} GB</span>
                <span>₹{oldPrice.toLocaleString('en-IN')}/mo</span>
              </div>
              <div style={{ display:'flex', justifyContent:'space-between' }}>
                <span>+{addGbNum} GB × ₹{Math.round(perGbRate)}/GB</span>
                <span style={{ fontWeight:600, color:'var(--warning)' }}>+₹{Math.round(addedCost).toLocaleString('en-IN')}</span>
              </div>
              <div style={{ borderTop:'1px solid var(--warning)', paddingTop:6, display:'flex', justifyContent:'space-between', fontWeight:800, color:'var(--warning)' }}>
                <span>New total / month</span>
                <span>₹{newPrice.toLocaleString('en-IN')}</span>
              </div>
            </div>
          </div>
        )}

        <div style={{ marginTop:10, fontSize:13, color:'var(--text-muted)' }}>
          Current: {storageModal?.used_storage_gb} / {storageModal?.total_storage_gb} GB used
        </div>
      </Modal>

      {/* Plan Modal */}
      <Modal open={!!planModal} onClose={() => setPlanModal(null)}
        title={`Renew Subscription — ${planModal?.company_name}`} size="sm"
        footer={<>
          <Button variant="secondary" onClick={() => setPlanModal(null)}>Cancel</Button>
          <Button variant="primary" loading={planMut.isPending}
            onClick={() => planMut.mutate({ id: planModal.id, days: planDays })}>
            Renew
          </Button>
        </>}>
        <Field label="Subscription Plan">
          <Select value={planDays} onChange={e => setPlanDays(e.target.value)}>
            <option value="30">Monthly (30 days)</option>
            <option value="90">Quarterly (90 days)</option>
            <option value="180">Half-Yearly (180 days)</option>
            <option value="365">Yearly (365 days)</option>
          </Select>
        </Field>
        <div style={{ marginTop:10, fontSize:13, color:'var(--text-muted)' }}>
          Current end: {fmt.date(planModal?.subscription_end)}
        </div>
      </Modal>

      <ConfirmModal open={!!deleteModal} onClose={() => setDeleteModal(null)}
        title="Delete Client"
        message={`Permanently delete "${deleteModal?.company_name}"? All data will be lost.`}
        loading={deleteMut.isPending}
        onConfirm={() => deleteMut.mutate(deleteModal.id)} />
    </div>
  );
}
// loading.js — skeleton shown while page data loads
export default function Loading() {
  return (
    <div>
      <div style={{display:'flex',justifyContent:'space-between',alignItems:'center',marginBottom:24}}>
        <div><div className="skeleton" style={{width:200,height:28,marginBottom:8}} /><div className="skeleton" style={{width:140,height:16}} /></div>
        <div className="skeleton" style={{width:120,height:40}} />
      </div>
      <div style={{display:'grid',gridTemplateColumns:'repeat(auto-fit,minmax(200px,1fr))',gap:16,marginBottom:24}}>
        {[...Array(4)].map((_,i)=><div key={i} className="skeleton" style={{height:100,borderRadius:20}} />)}
      </div>
      <div className="skeleton" style={{height:300,borderRadius:20}} />
    </div>
  );
}
// src/app/(superadmin)/dashboard/page.js
'use client';
import { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { getDashboardSystem, getStorageOverview } from '../../../lib/api';
import { fmt, daysLeft, subscriptionColor } from '../../../lib/utils';
import Card from '../../../components/ui/Card';
import Badge from '../../../components/ui/Badge';
import ProgressBar from '../../../components/ui/ProgressBar';
import Button from '../../../components/ui/Button';
import Modal from '../../../components/ui/Modal';
import { AlertTriangle, CheckCircle, Users, HardDrive, TrendingUp, IndianRupee } from 'lucide-react';
import Link from 'next/link';

function ColorCard({ title, value, subtitle, gradient, icon, onClick }) {
  return (
    <div onClick={onClick}
      style={{
        background: gradient, borderRadius:'var(--radius-lg)', padding:'28px 24px',
        color:'white', position:'relative', overflow:'hidden',
        boxShadow:'0 8px 24px rgba(0,0,0,.15)',
        cursor: onClick ? 'pointer' : 'default',
        transition:'transform .18s, box-shadow .18s',
      }}
      onMouseEnter={e => { if (onClick) { e.currentTarget.style.transform='translateY(-2px)'; e.currentTarget.style.boxShadow='0 12px 32px rgba(0,0,0,.2)'; }}}
      onMouseLeave={e => { e.currentTarget.style.transform='none'; e.currentTarget.style.boxShadow='0 8px 24px rgba(0,0,0,.15)'; }}
    >
      <div style={{ position:'absolute', right:-20, top:-20, width:120, height:120, borderRadius:'50%', background:'rgba(255,255,255,.12)' }} />
      <div style={{ position:'absolute', right:30, bottom:-30, width:80, height:80, borderRadius:'50%', background:'rgba(255,255,255,.08)' }} />
      <div style={{ width:44, height:44, borderRadius:12, background:'rgba(255,255,255,.25)', display:'flex', alignItems:'center', justifyContent:'center', marginBottom:16 }}>
        {icon}
      </div>
      <div style={{ fontSize:15, fontWeight:600, opacity:.9, marginBottom:8 }}>{title}</div>
      <div style={{ fontSize:32, fontWeight:800, lineHeight:1, marginBottom:8 }}>{value}</div>
      {subtitle && <div style={{ fontSize:13, opacity:.85, fontWeight:500 }}>{subtitle}</div>}
      {onClick && <div style={{ fontSize:11, opacity:.7, marginTop:8 }}>Click to view details →</div>}
    </div>
  );
}

export default function SADashboard() {
  const { data: dash }    = useQuery({ queryKey:['sa-dashboard'],    queryFn: getDashboardSystem, refetchInterval: 60_000 });
  const { data: storage } = useQuery({ queryKey:['storage-overview'], queryFn: getStorageOverview, refetchInterval: 60_000 });

  const [revenueModal, setRevenueModal] = useState(false);

  const s              = dash?.stats         || {};
  const clients        = dash?.recent_clients || [];
  const expiring       = dash?.expiring_soon  || [];
  const storageClients = storage?.clients     || [];
  const revenueData    = dash?.revenue_breakdown || [];
  const usedPct        = s.total_storage_gb ? Math.round((s.used_storage_gb / s.total_storage_gb) * 100) : 0;

  const monthlyRevenue = Number(s.monthly_revenue || 0);
  const totalRevenue   = Number(s.total_contracted_revenue || 0);

  return (
    <div>
      <div className="page-header">
        <div><h2>System Overview</h2><p>All clients and system health at a glance</p></div>
        <Link href="/clients/new"><Button variant="primary">+ New Client</Button></Link>
      </div>

      {expiring.length > 0 && (
        <div style={{ background:'var(--danger-10)', border:'1px solid var(--danger)', borderRadius:'var(--radius-md)', padding:'14px 18px', marginBottom:20, display:'flex', alignItems:'center', gap:12 }}>
          <AlertTriangle size={20} color="var(--danger)" />
          <span style={{ fontWeight:700, color:'var(--danger)', fontSize:14 }}>
            🚨 {expiring.length} subscription{expiring.length>1?'s':''} expiring within 7 days
          </span>
          <Link href="/clients" style={{ marginLeft:'auto' }}>
            <Button variant="danger" size="sm">View All</Button>
          </Link>
        </div>
      )}

      {/* Colored stat cards — Feature 11: Revenue card added */}
      <div style={{ display:'grid', gridTemplateColumns:'repeat(auto-fit, minmax(200px, 1fr))', gap:20, marginBottom:28 }}>
        <ColorCard title="Total Clients"  value={s.total_clients||0}  subtitle={`${s.active_clients||0} active`}
          gradient="linear-gradient(135deg, #667eea 0%, #764ba2 100%)" icon={<Users size={22} color="white" />} />
        <ColorCard title="Active Clients" value={s.active_clients||0} subtitle={`${s.inactive_clients||0} inactive`}
          gradient="linear-gradient(135deg, #11998e 0%, #38ef7d 100%)" icon={<CheckCircle size={22} color="white" />} />
        <ColorCard title="Expiring Soon"  value={s.expiring_soon||0}  subtitle="Within 7 days"
          gradient="linear-gradient(135deg, #f093fb 0%, #f5576c 100%)" icon={<AlertTriangle size={22} color="white" />} />
        <ColorCard title="Total Storage"  value={`${s.total_storage_gb||0} GB`} subtitle={`${s.used_storage_gb||0} GB used (${usedPct}%)`}
          gradient="linear-gradient(135deg, #4facfe 0%, #00f2fe 100%)" icon={<HardDrive size={22} color="white" />} />
        {/* Feature 11: Revenue card */}
        <ColorCard
          title="Monthly Revenue"
          value={`₹${monthlyRevenue.toLocaleString('en-IN')}`}
          subtitle={`${s.active_clients||0} active clients`}
          gradient="linear-gradient(135deg, #f7971e 0%, #ffd200 100%)"
          icon={<TrendingUp size={22} color="white" />}
          onClick={() => setRevenueModal(true)}
        />
      </div>

      <div className="two-col" style={{ marginBottom:24 }}>
        <Card title="Expiring Soon" subtitle="Subscriptions ending within 7 days"
          action={<Link href="/clients"><Button variant="ghost" size="sm">View all</Button></Link>}>
          {expiring.length === 0 ? (
            <div className="empty"><div style={{ fontSize:32, marginBottom:8 }}>✅</div><div className="empty__title">All subscriptions healthy</div></div>
          ) : (
            <div className="table-wrap">
              <table className="table">
                <thead><tr><th>Client</th><th>Ends</th><th>Days</th></tr></thead>
                <tbody>
                  {expiring.map(c => {
                    const d = daysLeft(c.subscription_end);
                    return (
                      <tr key={c.id}>
                        <td><div className="table__name">{c.company_name}</div></td>
                        <td style={{ fontSize:13 }}>{fmt.date(c.subscription_end)}</td>
                        <td><Badge variant={subscriptionColor(d)}>{d === 0 ? 'Today!' : `${d}d left`}</Badge></td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          )}
        </Card>

        <Card title="Storage Usage" subtitle="Per client disk usage"
          action={<Link href="/storage"><Button variant="ghost" size="sm">View all</Button></Link>}>
          <div style={{ display:'flex', flexDirection:'column', gap:14 }}>
            {storageClients.slice(0,5).map(c => (
              <div key={c.id}>
                <div style={{ display:'flex', justifyContent:'space-between', marginBottom:6, fontSize:13 }}>
                  <span style={{ fontWeight:600, color:'var(--text-heading)' }}>{c.company_name}</span>
                  <span style={{ color:'var(--text-muted)' }}>{c.used_storage_gb}/{c.total_storage_gb} GB</span>
                </div>
                <ProgressBar value={c.usage_pct||0} max={100} size="sm" />
              </div>
            ))}
            {storageClients.length === 0 && <div className="empty"><div className="empty__title">No clients yet</div></div>}
          </div>
        </Card>
      </div>

      <Card title="Recent Clients">
        <div className="table-wrap">
          <table className="table">
            <thead><tr><th>Company</th><th>Storage</th><th>Subscription</th><th>Monthly</th><th>Status</th><th></th></tr></thead>
            <tbody>
              {clients.map(c => {
                const d = daysLeft(c.subscription_end);
                return (
                  <tr key={c.id}>
                    <td><div className="table__name">{c.company_name}</div></td>
                    <td style={{ fontSize:13 }}>{c.used_storage_gb}/{c.total_storage_gb} GB</td>
                    <td><Badge variant={subscriptionColor(d)}>{d > 0 ? `${d}d left` : 'Expired'}</Badge></td>
                    <td style={{ fontSize:13, fontWeight:600, color:'var(--success)' }}>₹{Number(c.pricing||0).toLocaleString('en-IN')}</td>
                    <td><Badge variant={c.is_active?'success':'danger'} dot>{c.is_active?'Active':'Inactive'}</Badge></td>
                    <td><Link href={`/clients/${c.id}`}><Button variant="ghost" size="sm">View</Button></Link></td>
                  </tr>
                );
              })}
              {clients.length === 0 && <tr><td colSpan={6}><div className="empty"><div className="empty__title">No clients yet</div></div></td></tr>}
            </tbody>
          </table>
        </div>
      </Card>

      {/* Feature 11: Revenue detail modal */}
      <Modal open={revenueModal} onClose={() => setRevenueModal(false)} title="Revenue Breakdown" size="lg">
        <div style={{ marginBottom:20, display:'flex', gap:20 }}>
          <div style={{ background:'var(--success-10)', borderRadius:'var(--radius-md)', padding:'16px 24px', flex:1, textAlign:'center' }}>
            <div style={{ fontSize:12, color:'var(--text-muted)', marginBottom:4 }}>Monthly Active Revenue</div>
            <div style={{ fontSize:28, fontWeight:800, color:'var(--success)' }}>₹{monthlyRevenue.toLocaleString('en-IN')}</div>
          </div>
          <div style={{ background:'var(--primary-10)', borderRadius:'var(--radius-md)', padding:'16px 24px', flex:1, textAlign:'center' }}>
            <div style={{ fontSize:12, color:'var(--text-muted)', marginBottom:4 }}>Total Contracted</div>
            <div style={{ fontSize:28, fontWeight:800, color:'var(--primary)' }}>₹{totalRevenue.toLocaleString('en-IN')}</div>
          </div>
        </div>
        <div className="table-wrap">
          <table className="table">
            <thead><tr><th>Company</th><th>Plan ₹/mo</th><th>Days Active</th><th>Subscription End</th><th>Days Left</th><th>Status</th></tr></thead>
            <tbody>
              {revenueData.map(c => {
                const d = daysLeft(c.subscription_end);
                return (
                  <tr key={c.id}>
                    <td><div className="table__name">{c.company_name}</div></td>
                    <td style={{ fontWeight:700, color:'var(--success)' }}>₹{Number(c.pricing||0).toLocaleString('en-IN')}</td>
                    <td style={{ fontSize:13 }}>{c.days_active || 0}d</td>
                    <td style={{ fontSize:13 }}>{fmt.date(c.subscription_end)}</td>
                    <td><Badge variant={subscriptionColor(d)}>{d > 0 ? `${d}d` : 'Expired'}</Badge></td>
                    <td><Badge variant={c.is_active?'success':'danger'} dot>{c.is_active?'Active':'Inactive'}</Badge></td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      </Modal>
    </div>
  );
}
// src/app/(superadmin)/notifications/page.js
'use client';
import { useState } from 'react';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { getAdminNotifs, createNotification, deleteNotification, getClients } from '../../../lib/api';
import { fmt } from '../../../lib/utils';
import Card from '../../../components/ui/Card';
import Badge from '../../../components/ui/Badge';
import Button from '../../../components/ui/Button';
import Modal from '../../../components/ui/Modal';
import ConfirmModal from '../../../components/ui/ConfirmModal';
import { Field, Input, Select } from '../../../components/ui/Input';
import { useToast } from '../../../components/ui/Toast';
import { Plus, Trash2, Send, Users, Globe } from 'lucide-react';

const TYPE_META = {
  info:    { label:'Info',    color:'var(--primary)',  bg:'var(--primary-10)',  icon:'ℹ️' },
  feature: { label:'Feature', color:'#8B5CF6',         bg:'rgba(139,92,246,.1)', icon:'✨' },
  warning: { label:'Warning', color:'var(--warning)',  bg:'var(--warning-10)', icon:'⚠️' },
  urgent:  { label:'Urgent',  color:'var(--danger)',   bg:'var(--danger-10)',  icon:'🚨' },
};

export default function NotificationsPage() {
  const toast = useToast();
  const qc    = useQueryClient();
  const inv   = () => qc.invalidateQueries({ queryKey: ['admin-notifs'] });

  const { data }         = useQuery({ queryKey: ['admin-notifs'], queryFn: getAdminNotifs });
  const { data: cData }  = useQuery({ queryKey: ['clients'],      queryFn: getClients });

  const notifications = data?.notifications || [];
  const clients       = cData?.clients || [];

  const [modal,        setModal]        = useState(false);
  const [deleteModal,  setDeleteModal]  = useState(null);
  const [selClients,   setSelClients]   = useState([]);

  const blank = { title:'', message:'', type:'info', target:'all' };
  const [form, setForm] = useState(blank);

  const createMut = useMutation({
    mutationFn: (payload) => createNotification(payload),
    onSuccess: () => { inv(); setModal(false); setForm(blank); setSelClients([]); toast('Notification sent!'); },
    onError:   (e) => toast(e.message, 'danger'),
  });

  const deleteMut = useMutation({
    mutationFn: (id) => deleteNotification(id),
    onSuccess: () => { inv(); setDeleteModal(null); toast('Notification deleted'); },
    onError:   (e) => toast(e.message, 'danger'),
  });

  const toggleClient = (id) =>
    setSelClients(prev => prev.includes(id) ? prev.filter(x => x !== id) : [...prev, id]);

  const handleSend = () => {
    if (!form.title.trim()) return toast('Title required', 'warning');
    if (!form.message.trim()) return toast('Message required', 'warning');
    if (form.target === 'specific' && selClients.length === 0) return toast('Select at least one client', 'warning');
    createMut.mutate({ ...form, client_ids: form.target === 'specific' ? selClients : [] });
  };

  return (
    <div>
      <div className="page-header">
        <div>
          <h2>Notifications</h2>
          <p>Send announcements, feature updates, and alerts to your clients</p>
        </div>
        <Button variant="primary" onClick={() => { setForm(blank); setSelClients([]); setModal(true); }}>
          <Plus size={16} /> Send Notification
        </Button>
      </div>

      {/* Quick stats */}
      <div style={{ display:'grid', gridTemplateColumns:'repeat(4,1fr)', gap:16, marginBottom:24 }}>
        {Object.entries(TYPE_META).map(([type, meta]) => {
          const count = notifications.filter(n => n.type === type).length;
          return (
            <div key={type} style={{ background:'white', borderRadius:'var(--radius-md)', padding:'16px 20px', boxShadow:'var(--shadow-sm)', borderLeft:`4px solid ${meta.color}` }}>
              <div style={{ fontSize:24, marginBottom:4 }}>{meta.icon}</div>
              <div style={{ fontSize:22, fontWeight:800, color: meta.color }}>{count}</div>
              <div style={{ fontSize:12, color:'var(--text-muted)', fontWeight:600, textTransform:'uppercase' }}>{meta.label}</div>
            </div>
          );
        })}
      </div>

      {/* Notifications list */}
      <div style={{ display:'flex', flexDirection:'column', gap:12 }}>
        {notifications.length === 0 && (
          <Card>
            <div className="empty">
              <div style={{ fontSize:48, marginBottom:12 }}>📢</div>
              <div className="empty__title">No notifications sent yet</div>
              <p style={{ marginTop:4, marginBottom:16 }}>Send your first notification to clients</p>
              <Button variant="primary" onClick={() => setModal(true)}>Send Notification</Button>
            </div>
          </Card>
        )}
        {notifications.map(n => {
          const meta = TYPE_META[n.type] || TYPE_META.info;
          return (
            <div key={n.id} style={{ background:'white', borderRadius:'var(--radius-lg)', padding:'20px 24px', boxShadow:'var(--shadow-sm)', border:'1px solid var(--border)', display:'flex', gap:16 }}>
              {/* Type icon */}
              <div style={{ width:44, height:44, borderRadius:'var(--radius-md)', background: meta.bg, display:'flex', alignItems:'center', justifyContent:'center', fontSize:22, flexShrink:0 }}>
                {meta.icon}
              </div>

              {/* Content */}
              <div style={{ flex:1, minWidth:0 }}>
                <div style={{ display:'flex', alignItems:'center', gap:10, marginBottom:6, flexWrap:'wrap' }}>
                  <span style={{ fontWeight:700, fontSize:15, color:'var(--text-heading)' }}>{n.title}</span>
                  <Badge variant={n.type === 'urgent' ? 'danger' : n.type === 'warning' ? 'warning' : 'primary'}>
                    {meta.label}
                  </Badge>
                  <div style={{ display:'flex', alignItems:'center', gap:4, fontSize:12, color:'var(--text-muted)' }}>
                    {n.target === 'all' ? <><Globe size={12} /> All clients</> : <><Users size={12} /> {n.target_count} specific</>}
                  </div>
                  <span style={{ fontSize:12, color:'var(--text-muted)', marginLeft:'auto' }}>
                    {fmt.ago(n.created_at)} · {n.read_count} read
                  </span>
                </div>
                <p style={{ fontSize:14, color:'var(--text-body)', lineHeight:1.6 }}>{n.message}</p>
              </div>

              {/* Delete */}
              <Button variant="ghost" size="sm" onClick={() => setDeleteModal(n)} style={{ flexShrink:0, alignSelf:'flex-start' }}>
                <Trash2 size={14} color="var(--danger)" />
              </Button>
            </div>
          );
        })}
      </div>

      {/* Send modal */}
      <Modal open={modal} onClose={() => setModal(false)} title="Send Notification to Clients"
        footer={<>
          <Button variant="secondary" onClick={() => setModal(false)}>Cancel</Button>
          <Button variant="primary" loading={createMut.isPending} onClick={handleSend}>
            <Send size={14} /> Send
          </Button>
        </>}>
        <div className="form-grid">

          {/* Type */}
          <div style={{ display:'grid', gridTemplateColumns:'repeat(4,1fr)', gap:8 }}>
            {Object.entries(TYPE_META).map(([type, meta]) => (
              <button key={type} type="button" onClick={() => setForm(f => ({...f, type}))}
                style={{ padding:'10px 8px', borderRadius:'var(--radius-sm)', cursor:'pointer', textAlign:'center', fontSize:12, fontWeight:700,
                  border:`2px solid ${form.type===type ? meta.color : 'var(--border)'}`,
                  background: form.type===type ? meta.bg : 'white',
                  color: form.type===type ? meta.color : 'var(--text-muted)',
                  transition:'all .15s' }}>
                <div style={{ fontSize:18, marginBottom:4 }}>{meta.icon}</div>
                {meta.label}
              </button>
            ))}
          </div>

          <Field label="Title *">
            <Input placeholder="e.g. New Feature: Display Temperature Monitoring"
              value={form.title} onChange={e => setForm(f => ({...f, title: e.target.value}))} />
          </Field>

          <Field label="Message *">
            <textarea
              placeholder="Write your message here. Describe the feature, update, or alert..."
              value={form.message}
              onChange={e => setForm(f => ({...f, message: e.target.value}))}
              rows={4}
              className="input"
              style={{ resize:'vertical', minHeight:100 }}
            />
          </Field>

          {/* Target */}
          <Field label="Send To">
            <div style={{ display:'flex', gap:8 }}>
              {[
                { val:'all',      label:'All Clients',      icon:<Globe size={14}/> },
                { val:'specific', label:'Specific Clients', icon:<Users size={14}/> },
              ].map(opt => (
                <button key={opt.val} type="button" onClick={() => setForm(f => ({...f, target: opt.val}))}
                  style={{ flex:1, padding:'10px 12px', borderRadius:'var(--radius-sm)', cursor:'pointer', fontSize:13, fontWeight:600, display:'flex', alignItems:'center', justifyContent:'center', gap:6,
                    border:`2px solid ${form.target===opt.val ? 'var(--primary)' : 'var(--border)'}`,
                    background: form.target===opt.val ? 'var(--primary-10)' : 'white',
                    color: form.target===opt.val ? 'var(--primary)' : 'var(--text-muted)',
                    transition:'all .15s' }}>
                  {opt.icon} {opt.label}
                </button>
              ))}
            </div>
          </Field>

          {/* Specific client picker */}
          {form.target === 'specific' && (
            <div>
              <div style={{ fontSize:13, fontWeight:600, color:'var(--text-body)', marginBottom:8 }}>
                Select Clients ({selClients.length} selected)
              </div>
              <div style={{ display:'flex', flexDirection:'column', gap:6, maxHeight:200, overflowY:'auto' }}>
                {clients.map(c => {
                  const sel = selClients.includes(c.id);
                  return (
                    <div key={c.id} onClick={() => toggleClient(c.id)}
                      style={{ display:'flex', alignItems:'center', gap:10, padding:'10px 12px', borderRadius:'var(--radius-sm)', cursor:'pointer',
                        border:`1.5px solid ${sel ? 'var(--primary)' : 'var(--border)'}`,
                        background: sel ? 'var(--primary-10)' : 'white', transition:'all .15s' }}>
                      <div style={{ width:18, height:18, borderRadius:4, border:`2px solid ${sel?'var(--primary)':'var(--border)'}`, background:sel?'var(--primary)':'white', display:'flex', alignItems:'center', justifyContent:'center', flexShrink:0 }}>
                        {sel && <span style={{ color:'white', fontSize:11, fontWeight:800 }}>✓</span>}
                      </div>
                      <div>
                        <div style={{ fontWeight:600, fontSize:13, color:'var(--text-heading)' }}>{c.company_name}</div>
                        <div style={{ fontSize:11, color:'var(--text-muted)' }}>{c.admin_username}</div>
                      </div>
                      <Badge variant={c.is_active?'success':'muted'} style={{ marginLeft:'auto' }}>{c.is_active?'Active':'Inactive'}</Badge>
                    </div>
                  );
                })}
              </div>
            </div>
          )}

          {/* Preview */}
          {(form.title || form.message) && (
            <div style={{ background: TYPE_META[form.type]?.bg, border:`1px solid ${TYPE_META[form.type]?.color}`, borderRadius:'var(--radius-md)', padding:'14px 16px' }}>
              <div style={{ fontSize:11, fontWeight:700, color: TYPE_META[form.type]?.color, textTransform:'uppercase', letterSpacing:'.06em', marginBottom:8 }}>
                {TYPE_META[form.type]?.icon} Preview — what clients will see
              </div>
              {form.title && <div style={{ fontWeight:700, fontSize:14, color:'var(--text-heading)', marginBottom:4 }}>{form.title}</div>}
              {form.message && <div style={{ fontSize:13, color:'var(--text-body)', lineHeight:1.5 }}>{form.message}</div>}
            </div>
          )}
        </div>
      </Modal>

      <ConfirmModal open={!!deleteModal} onClose={() => setDeleteModal(null)}
        title="Delete Notification"
        message={`Delete "${deleteModal?.title}"? Clients will no longer see this notification.`}
        loading={deleteMut.isPending}
        onConfirm={() => deleteMut.mutate(deleteModal.id)} />
    </div>
  );
}
'use client';
// src/app/(superadmin)/storage/page.js
import { useQuery } from '@tanstack/react-query';
import { getStorageOverview } from '../../../lib/api';
import Card       from '../../../components/ui/Card';
import Badge      from '../../../components/ui/Badge';
import ProgressBar from '../../../components/ui/ProgressBar';
import StatCard   from '../../../components/ui/StatCard';
import { HardDrive, AlertTriangle } from 'lucide-react';

export default function StoragePage() {
  const { data }  = useQuery({ queryKey:['storage-overview'], queryFn: getStorageOverview });
  const clients   = data?.clients || [];
  const totals    = data?.totals  || {};
  const alerts    = data?.alerts  || [];

  // Total monthly revenue from all active clients
  const totalRevenue = clients
    .filter(c => c.is_active)
    .reduce((sum, c) => sum + Number(c.pricing || 0), 0);

  return (
    <div>
      <div className="page-header">
        <div><h2>Storage Monitor</h2><p>Media storage usage across all clients</p></div>
      </div>

      <div className="stats-grid" style={{ gridTemplateColumns:'repeat(4,1fr)', marginBottom:24 }}>
        <StatCard icon={HardDrive} label="Total Allocated" value={`${totals.total_allocated||0} GB`} color="primary"/>
        <StatCard icon={HardDrive} label="Total Used"      value={`${totals.total_used||0} GB`}      color="warning"/>
        <StatCard icon={AlertTriangle} label="Over 80% Usage" value={alerts.length}                  color="danger"/>
        <StatCard icon={HardDrive} label="Monthly Revenue" value={`₹${totalRevenue.toLocaleString('en-IN')}`} color="success"/>
      </div>

      {alerts.length > 0 && (
        <div style={{ background:'var(--danger-10)', border:'1px solid var(--danger)', borderRadius:'var(--radius-md)', padding:'12px 16px', marginBottom:20, display:'flex', alignItems:'center', gap:10 }}>
          <AlertTriangle size={16} color="var(--danger)"/>
          <span style={{ fontSize:13, color:'var(--danger)', fontWeight:600 }}>
            {alerts.length} client(s) using over 80% of their allocated storage
          </span>
        </div>
      )}

      {/* Company-level storage only — no per-display breakdown */}
      <Card title="Media Storage by Client" subtitle="Total media files uploaded vs allocated storage per company">
        <div className="table-wrap">
          <table className="table">
            <thead>
              <tr>
                <th>Client</th><th>Database</th>
                <th>Displays</th>
                <th>Base Storage</th>
                <th>Used</th><th>Allocated</th>
                <th>Usage</th>
                <th>Monthly ₹</th>
                <th>Status</th>
              </tr>
            </thead>
            <tbody>
              {clients.map(c => {
                const extraGb    = Math.max(0, c.total_storage_gb - c.devices_required);
                const baseGb     = c.devices_required;
                return (
                  <tr key={c.id}>
                    <td><div className="table__name">{c.company_name}</div></td>
                    <td><code style={{ fontSize:11 }}>{c.database_name}</code></td>
                    <td style={{ textAlign:'center', fontWeight:600 }}>{c.devices_required}</td>
                    <td style={{ fontSize:12, color:'var(--text-muted)' }}>
                      {baseGb} GB base
                      {extraGb > 0 && <span style={{ color:'var(--warning)', marginLeft:4 }}>+{extraGb} extra</span>}
                    </td>
                    <td style={{ fontWeight:600 }}>{c.used_storage_gb} GB</td>
                    <td>{c.total_storage_gb} GB</td>
                    <td style={{ minWidth:150 }}>
                      <div style={{ display:'flex', alignItems:'center', gap:8 }}>
                        <ProgressBar value={c.usage_pct||0} size="sm" style={{ flex:1 }}/>
                        <span style={{ fontSize:12, fontWeight:700, minWidth:36 }}>{c.usage_pct||0}%</span>
                      </div>
                    </td>
                    <td style={{ fontWeight:700, color:'var(--success)', fontSize:13 }}>
                      ₹{Number(c.pricing||0).toLocaleString('en-IN')}
                    </td>
                    <td>
                      <Badge variant={c.is_active?'success':'danger'}>{c.is_active?'Active':'Inactive'}</Badge>
                    </td>
                  </tr>
                );
              })}
              {clients.length === 0 && (
                <tr><td colSpan={9}>
                  <div className="empty"><div className="empty__title">No clients yet</div></div>
                </td></tr>
              )}
            </tbody>
          </table>
        </div>
      </Card>
    </div>
  );
}
