/*
 * tpc.c, batch front end for Turbo Pascal 3.01A (CP/M-80) under zxcc.
 *
 * TURBO.COM is a menu program with no command line.  This program runs it
 * under zxcc, in the directory of the source file, and types the menu keys,
 * waiting for each prompt before the next key (a key typed while TURBO
 * compiles is taken as "Abort compilation").
 *
 *   tpc [-v] [-t SECONDS] [-e HEX] [-o out.com] prog.pas
 *
 * -e sets the compile End address (hex, up to 4 digits).  Without it the
 * compiler default is used, which under zxcc is too high for RomWBW.
 *
 * Exit status: 0 compiled, 1 compile error (message on stderr),
 *              2 other failure (unexpected screen, timeout, missing file).
 *
 * One source for Linux/MacOS (POSIX) and Windows (Win32).  Locations come
 * from the environment, which the RomWBW build sets (Tools/Makefile.inc,
 * USETPASCAL, and Source/Apps/Pascal/Build.cmd):
 *   ZXCC       zxcc binary
 *   CPMDIR80   zxcc CP/M tools dir
 *   TPDIR      Turbo Pascal files
 * Defaults when not set:
 *   POSIX      RW (RomWBW checkout, default $HOME/personal-projects/RomWBW)
 *              with Tools/Linux/zxcc, Tools/cpm/, Source/Images/d_tpascal/u0
 *   Windows    relative to this program, which lives in Tools\tpc: ..\zxcc\zxcc.exe,
 *              ..\cpm\, ..\..\Source\Images\d_tpascal\u0
 *
 * On Windows zxcc is started with --pipe: its console output is then written
 * at once and a key is reported as waiting only when there is one, both
 * needed when zxcc runs on a pipe instead of a console.  Linux and MacOS zxcc
 * already work that way, so tpc does not pass the option there.
 *
 * The compiler files are not copied: BINDIR80 points at them, zxcc shows
 * them as drive A: and TURBO finds its overlay and messages there.  The
 * source stays where it is, and TURBO writes NAME.com next to it.
 * No libraries other than the C runtime.
 * Build on Linux/MacOS: cc -O2 -Wall -Wextra -o tpc tpc.c
 */
#ifndef _WIN32
#define _POSIX_C_SOURCE 200809L
#endif
#include <ctype.h>
#include <errno.h>
#include <limits.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>

#ifdef _WIN32
#include <io.h>
#include <windows.h>
typedef int ssize_t;
#define PATHSEP '\\'
#define PATHMAX MAX_PATH
#else
#include <dirent.h>
#include <poll.h>
#include <signal.h>
#include <strings.h>
#include <sys/wait.h>
#include <unistd.h>
#define PATHSEP '/'
#define PATHMAX PATH_MAX
#endif

#ifdef __GNUC__
#define NORETURN_PRINTF __attribute__((noreturn, format(printf, 2, 3)))
#else
#define NORETURN_PRINTF
#endif

#define BUFMAX (1 << 20)

static char *buf;
static size_t len, pos;
static double deadline;
static int verbose;
static const char *clean_dir, *clean_name; /* partial output to remove on failure */

static int isdirsep(int c)
{
#ifdef _WIN32
	return c == '/' || c == '\\';
#else
	return c == '/';
#endif
}

/* ---- platform layer ------------------------------------------------- */

#ifdef _WIN32

static HANDLE child = NULL, to_child = NULL, from_child = NULL;

static double now(void)
{
	LARGE_INTEGER f, c;
	QueryPerformanceFrequency(&f);
	QueryPerformanceCounter(&c);
	return (double)c.QuadPart / (double)f.QuadPart;
}

static void killchild(void)
{
	if (child) {
		TerminateProcess(child, 1);
		WaitForSingleObject(child, 5000);
		CloseHandle(child);
		child = NULL;
	}
}

static int file_exists(const char *dir, const char *name, char *found, size_t fsz)
{
	/* Windows file names are not case sensitive. */
	snprintf(found, fsz, "%s%c%s", dir, PATHSEP, name);
	return _access(found, 0) == 0;
}

static void remove_file(const char *p)
{
	remove(p);
}

static int move_file(const char *a, const char *b)
{
	return MoveFileEx(a, b, MOVEFILE_REPLACE_EXISTING | MOVEFILE_COPY_ALLOWED) ? 0 : -1;
}

static void absolute(char *p, size_t room)
{
	char r[PATHMAX];
	if (_fullpath(r, p, sizeof r)) snprintf(p, room, "%s", r);
}

/* Wait up to ms for output from TURBO: bytes read, 0 for none yet, -1 at the end. */
static ssize_t read_some(char *tmp, size_t n, int ms)
{
	double end = now() + ms / 1000.0;
	for (;;) {
		DWORD avail = 0, got = 0;
		if (!PeekNamedPipe(from_child, NULL, 0, NULL, &avail, NULL)) return -1;
		if (avail > 0) {
			if (!ReadFile(from_child, tmp, avail < n ? avail : (DWORD)n, &got, NULL) || got == 0) return -1;
			return (ssize_t)got;
		}
		if (now() >= end) return 0;
		Sleep(5);
	}
}

static int write_child(const char *s)
{
	DWORD done = 0;
	return WriteFile(to_child, s, (DWORD)strlen(s), &done, NULL) ? 0 : -1;
}

static void close_input(void)
{
	CloseHandle(to_child);
	to_child = NULL;
}

static int start_child(const char *zxcc, const char *dir, const char *cpm, const char *tpd)
{
	SECURITY_ATTRIBUTES sa;
	HANDLE in_r, in_w, out_r, out_w;
	STARTUPINFO si;
	PROCESS_INFORMATION pi;
	char cmd[2300];

	sa.nLength = sizeof sa;
	sa.lpSecurityDescriptor = NULL;
	sa.bInheritHandle = TRUE;
	if (!CreatePipe(&in_r, &in_w, &sa, 0) || !CreatePipe(&out_r, &out_w, &sa, 0)) return -1;
	SetHandleInformation(in_w, HANDLE_FLAG_INHERIT, 0);
	SetHandleInformation(out_r, HANDLE_FLAG_INHERIT, 0);

	memset(&si, 0, sizeof si);
	si.cb = sizeof si;
	si.dwFlags = STARTF_USESTDHANDLES;
	si.hStdInput = in_r;
	si.hStdOutput = out_w;
	si.hStdError = out_w;

	SetEnvironmentVariable("CPMDIR80", cpm);
	SetEnvironmentVariable("BINDIR80", tpd);
	SetEnvironmentVariable("LIBDIR80", tpd);
	SetEnvironmentVariable("INCDIR80", tpd);

	snprintf(cmd, sizeof cmd, "\"%s\" --pipe TURBO", zxcc);
	if (!CreateProcess(NULL, cmd, NULL, NULL, TRUE, 0, NULL, dir, &si, &pi)) return -1;
	CloseHandle(pi.hThread);
	CloseHandle(in_r);
	CloseHandle(out_w);
	child = pi.hProcess;
	to_child = in_w;
	from_child = out_r;
	return 0;
}

static void wait_child(void)
{
	WaitForSingleObject(child, 10000);
	CloseHandle(child);
	child = NULL;
}

static void default_paths(char *zxcc, size_t zs, char *cpm, size_t cs, char *tpd, size_t ts)
{
	char exe[PATHMAX], *s;
	if (!GetModuleFileName(NULL, exe, sizeof exe)) exe[0] = 0;
	s = strrchr(exe, '\\');
	if (s) *s = 0;
	snprintf(zxcc, zs, "%s\\..\\zxcc\\zxcc.exe", exe);
	snprintf(cpm, cs, "%s\\..\\cpm\\", exe);
	snprintf(tpd, ts, "%s\\..\\..\\Source\\Images\\d_tpascal\\u0", exe);
}

#else /* POSIX */

static pid_t child = -1;
static int to_child = -1, from_child = -1;

static double now(void)
{
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec + t.tv_nsec / 1e9;
}

static void killchild(void)
{
	if (child > 0) {
		kill(child, SIGKILL);
		waitpid(child, NULL, 0);
		child = -1;
	}
}

static int file_exists(const char *dir, const char *name, char *found, size_t fsz)
{
	DIR *d = opendir(dir);
	struct dirent *e;
	int ok = 0;
	if (!d) return 0;
	while ((e = readdir(d)))
		if (strcasecmp(e->d_name, name) == 0) {
			ok = snprintf(found, fsz, "%.1000s/%.255s", dir, e->d_name) < (int)fsz;
			break;
		}
	closedir(d);
	return ok;
}

static void remove_file(const char *p)
{
	unlink(p);
}

static int move_file(const char *a, const char *b)
{
	return rename(a, b);
}

static void absolute(char *p, size_t room)
{
	char r[PATH_MAX];
	if (realpath(p, r) && strlen(r) < room) memcpy(p, r, strlen(r) + 1);
}

/* Wait up to ms for output from TURBO: bytes read, 0 for none yet, -1 at the end. */
static ssize_t read_some(char *tmp, size_t n, int ms)
{
	struct pollfd p = { from_child, POLLIN, 0 };
	if (poll(&p, 1, ms) > 0) {
		ssize_t got = read(from_child, tmp, n);
		if (got > 0) return got;
		if (got == 0 || (errno != EINTR && errno != EAGAIN)) return -1;
	}
	return 0;
}

static int write_child(const char *s)
{
	return write(to_child, s, strlen(s)) < 0 ? -1 : 0;
}

static void close_input(void)
{
	close(to_child);
	to_child = -1;
}

static int start_child(const char *zxcc, const char *dir, const char *cpm, const char *tpd)
{
	int in_p[2], out_p[2];
	if (pipe(in_p) || pipe(out_p)) return -1;
	child = fork();
	if (child < 0) return -1;
	if (child == 0) {
		dup2(in_p[0], 0);
		dup2(out_p[1], 1);
		dup2(out_p[1], 2);
		close(in_p[0]); close(in_p[1]); close(out_p[0]); close(out_p[1]);
		if (chdir(dir)) _exit(127);
		setenv("CPMDIR80", cpm, 1);
		setenv("BINDIR80", tpd, 1);
		setenv("LIBDIR80", tpd, 1);
		setenv("INCDIR80", tpd, 1);
		execl(zxcc, zxcc, "TURBO", (char *)NULL);
		_exit(127);
	}
	close(in_p[0]); close(out_p[1]);
	to_child = in_p[1]; from_child = out_p[0];
	return 0;
}

static void wait_child(void)
{
	waitpid(child, NULL, 0);
	child = -1;
}

static void default_paths(char *zxcc, size_t zs, char *cpm, size_t cs, char *tpd, size_t ts)
{
	const char *home = getenv("HOME") ? getenv("HOME") : ".";
	const char *rw = getenv("RW");
	char rwd[1024];
	if (rw && *rw) snprintf(rwd, sizeof rwd, "%s", rw);
	else snprintf(rwd, sizeof rwd, "%s/personal-projects/RomWBW", home);
	snprintf(zxcc, zs, "%s/Tools/Linux/zxcc", rwd);
	snprintf(cpm, cs, "%s/Tools/cpm/", rwd);
	snprintf(tpd, ts, "%s/Source/Images/d_tpascal/u0", rwd);
}

#endif

/* ---- common part ----------------------------------------------------- */

static void fail(int code, const char *fmt, ...) NORETURN_PRINTF;
static void fail(int code, const char *fmt, ...)
{
	va_list ap;
	killchild();
	/* TURBO leaves a partial NAME.com behind when a compile fails. */
	if (clean_dir) {
		char p[1300];
		if (file_exists(clean_dir, clean_name, p, sizeof p)) remove_file(p);
	}
	fputs("tpc: ", stderr);
	va_start(ap, fmt);
	vfprintf(stderr, fmt, ap);
	va_end(ap);
	fputc('\n', stderr);
	exit(code);
}

/* Remove TURBO's screen codes (ESC [ params letter) and CRs while reading.
 * The state lives across reads, because the codes arrive in tiny pieces. */
static void append(const char *d, ssize_t n)
{
	static int st; /* 0 text, 1 after ESC, 2 inside ESC [ ... */
	for (ssize_t i = 0; i < n; i++) {
		unsigned char c = (unsigned char)d[i];
		if (st == 0) {
			if (c == 0x1b) st = 1;
			else if (c != '\r' && len < BUFMAX - 1) buf[len++] = (char)c;
		} else if (st == 1) {
			st = (c == '[') ? 2 : 0;
		} else if (isalpha(c)) {
			st = 0;
		}
	}
	buf[len] = 0;
}

/* Read more output, or fail on timeout or end of output. */
static void more(double limit, const char *what)
{
	double t = now();
	char tmp[4096];
	ssize_t n;
	int ms;
	if (limit > deadline) limit = deadline;
	if (t >= limit) fail(2, "timeout waiting for %s", what);
	ms = (int)((limit - t) * 1000) + 1;
	if (ms > 500) ms = 500;
	n = read_some(tmp, sizeof tmp, ms);
	if (n < 0) fail(2, "TURBO ended early, waiting for %s", what);
	if (n > 0) {
		if (verbose) fwrite(tmp, 1, (size_t)n, stderr);
		append(tmp, n);
	}
}

static void sendkeys(const char *s)
{
	pos = len;
	if (write_child(s) < 0) fail(2, "cannot write to TURBO");
}

/* ---- matching the TURBO screen --------------------------------------- */

/* A matcher looks for its pattern in s and returns the end of the match,
 * or NULL; *start is the beginning of the match when not NULL. */
typedef const char *(*matcher)(const char *s, const char **start);

static const char *skip_space(const char *p)
{
	while (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\v' || *p == '\f') p++;
	return p;
}

static const char *literal(const char *s, const char *lit, const char **start)
{
	const char *p = strstr(s, lit);
	if (!p) return NULL;
	if (start) *start = p;
	return p + strlen(lit);
}

/* lit, the rest of its line, then a line with the prompt ">" */
static const char *prompt_after(const char *s, const char *lit, const char **start)
{
	const char *p = s;
	while ((p = strstr(p, lit)) != NULL) {
		const char *nl = strchr(p + strlen(lit), '\n');
		if (nl) {
			const char *q = skip_space(nl + 1);
			if (*q == '>') {
				if (start) *start = p;
				return q + 1;
			}
		}
		p++;
	}
	return NULL;
}

static const char *m_first(const char *s, const char **st)  { return literal(s, "Include error messages (Y/N)? ", st); }
static const char *m_menu(const char *s, const char **st)   { return prompt_after(s, "Free:", st); }
static const char *m_work(const char *s, const char **st)   { return literal(s, "Work file name: ", st); }
static const char *m_load(const char *s, const char **st)   { return prompt_after(s, "Loading ", st); }
static const char *m_opts(const char *s, const char **st)   { return literal(s, "compile -> ", st); }
static const char *m_comf(const char *s, const char **st)   { return literal(s, "compile -> Com-file", st); }
static char end_want[32];
static const char *m_endp(const char *s, const char **st)   { return literal(s, "End address: ", st); }
static const char *m_endset(const char *s, const char **st) { return literal(s, end_want, st); }
static const char *m_data(const char *s, const char **st)   { return prompt_after(s, "Data:", st); }

/* Compiling, spaces, -->, spaces, the file name */
static const char *m_compiling(const char *s, const char **st)
{
	const char *p = s;
	while ((p = strstr(p, "Compiling")) != NULL) {
		const char *q = p + 9;
		if (isspace((unsigned char)*q)) {
			q = skip_space(q);
			if (!strncmp(q, "-->", 3) && isspace((unsigned char)q[3])) {
				q = skip_space(q + 3);
				if (*q && !isspace((unsigned char)*q)) {
					while (*q && !isspace((unsigned char)*q)) q++;
					if (st) *st = p;
					return q;
				}
			}
		}
		p++;
	}
	return NULL;
}

/* Error, a number, the rest of the line, and "Press <ESC>" on that line */
static const char *m_error(const char *s, const char **st)
{
	const char *p = s;
	while ((p = strstr(p, "Error")) != NULL) {
		const char *q = skip_space(p + 5);
		const char *digits = q;
		while (isdigit((unsigned char)*q)) q++;
		if (q > digits) {
			const char *eol = strchr(q, '\n');
			const char *esc = strstr(q, "Press <ESC>");
			if (esc && (!eol || esc < eol)) {
				if (st) *st = p;
				return esc + strlen("Press <ESC>");
			}
		}
		p++;
	}
	return NULL;
}

/* Case insensitive strstr. */
static const char *ifind(const char *s, const char *lit)
{
	size_t n = strlen(lit);
	for (; *s; s++) {
		size_t i = 0;
		while (i < n && s[i] && tolower((unsigned char)s[i]) == tolower((unsigned char)lit[i])) i++;
		if (i == n) return s;
	}
	return NULL;
}

/* Wait for the pattern in the output since the last send; returns its end. */
static size_t expect(matcher m, const char *what, double step)
{
	double limit = now() + step;
	for (;;) {
		const char *e = m(buf + pos, NULL);
		if (e) {
			pos = (size_t)(e - buf);
			return pos;
		}
		more(limit, what);
	}
}

/* ---- file names ------------------------------------------------------ */

static char *dirpart(const char *path)
{
	char *d = strdup(path), *s = NULL, *p;
	for (p = d; *p; p++)
		if (isdirsep((unsigned char)*p)) s = p;
	if (!s) { free(d); return strdup("."); }
	if (s == d) s[1] = 0; else *s = 0;
	return d;
}

static const char *basepart(const char *path)
{
	const char *b = path, *p;
	for (p = path; *p; p++)
		if (isdirsep((unsigned char)*p)) b = p + 1;
	return b;
}

static void trailing_sep(char *p, size_t room)
{
	size_t n = strlen(p);
	if (n && !isdirsep((unsigned char)p[n - 1]) && n + 1 < room) {
		p[n] = PATHSEP;
		p[n + 1] = 0;
	}
}

int main(int argc, char **argv)
{
	const char *out = NULL, *src = NULL, *endaddr = NULL;
	int timeout = 90, opt;

	/* Options may come before or after the file name, so no getopt. */
	for (opt = 1; opt < argc; opt++) {
		if (!strcmp(argv[opt], "-v")) verbose = 1;
		else if (!strcmp(argv[opt], "-t") && opt + 1 < argc) timeout = atoi(argv[++opt]);
		else if (!strcmp(argv[opt], "-e") && opt + 1 < argc) endaddr = argv[++opt];
		else if (!strcmp(argv[opt], "-o") && opt + 1 < argc) out = argv[++opt];
		else if (argv[opt][0] != '-' && !src) src = argv[opt];
		else src = NULL, opt = argc;
	}
	if (!src) {
		fputs("usage: tpc [-v] [-t SECONDS] [-e HEX] [-o out.com] prog.pas\n", stderr);
		return 2;
	}

	char endhex[8] = "";
	if (endaddr) {
		size_t n = strlen(endaddr), i;
		if (n < 1 || n > 4) n = 0;
		for (i = 0; i < n; i++) if (!isxdigit((unsigned char)endaddr[i])) n = 0;
		if (!n) {
			fputs("tpc: -e needs a hex address of 1 to 4 digits\n", stderr);
			return 2;
		}
		for (i = 0; i < n; i++) endhex[i] = (char)toupper((unsigned char)endaddr[i]);
		/* TURBO shows the value as 4 digits */
		snprintf(end_want, sizeof end_want, "End   address: %04X (", (unsigned)strtoul(endhex, NULL, 16));
	}

	char zxcc[1100], cpm[1100], tpd[1100];
	const char *e;
	default_paths(zxcc, sizeof zxcc, cpm, sizeof cpm, tpd, sizeof tpd);
	if ((e = getenv("ZXCC")) && *e) snprintf(zxcc, sizeof zxcc, "%s", e);
	if ((e = getenv("CPMDIR80")) && *e) snprintf(cpm, sizeof cpm, "%s", e);
	if ((e = getenv("TPDIR")) && *e) snprintf(tpd, sizeof tpd, "%s", e);
	/* The child runs in the source directory, so paths must not be relative. */
	absolute(zxcc, sizeof zxcc);
	absolute(cpm, sizeof cpm);
	absolute(tpd, sizeof tpd);
	/* BINDIR80 and CPMDIR80 need a trailing separator. */
	trailing_sep(tpd, sizeof tpd);
	trailing_sep(cpm, sizeof cpm);

	struct stat sb;
	if (stat(src, &sb) || stat(zxcc, &sb)) fail(2, "not found: %s or %s", src, zxcc);
	char chk[1200], tmp[1300];
	if (!file_exists(tpd, "TURBO.COM", chk, sizeof chk)) fail(2, "not found: %sTURBO.COM", tpd);

	/* Work file name: source base name, 1 to 8 letters or digits, upper case. */
	const char *base = basepart(src);
	char name[16];
	size_t nl = strcspn(base, ".");
	if (nl < 1 || nl > 8) fail(2, "source name must be 1 to 8 characters before the dot: %s", base);
	for (size_t i = 0; i < nl; i++) {
		if (!isalnum((unsigned char)base[i]) && base[i] != '_') fail(2, "bad character in source name: %s", base);
		name[i] = (char)toupper((unsigned char)base[i]);
	}
	name[nl] = 0;

	char *dir = dirpart(src);
	char stale[1300];
	char result[64];
	snprintf(result, sizeof result, "%s.com", name);
	if (file_exists(dir, result, stale, sizeof stale)) remove_file(stale);

	clean_dir = dir;
	clean_name = result;
	buf = malloc(BUFMAX);
	if (!buf) fail(2, "out of memory");
#ifndef _WIN32
	signal(SIGPIPE, SIG_IGN);
#endif

	char rundir[1300];
	snprintf(rundir, sizeof rundir, "%s", dir);
	absolute(rundir, sizeof rundir);
	deadline = now() + timeout;
	if (start_child(zxcc, rundir, cpm, tpd) < 0) fail(2, "cannot start %s", zxcc);

	expect(m_first, "first question", 20);
	sendkeys("Y");
	expect(m_menu, "main menu", 20);

	sendkeys("W");
	expect(m_work, "work file prompt", 20);
	snprintf(tmp, sizeof tmp, "%s\r", name);
	sendkeys(tmp);
	{
		/* "Loading" is also printed for the message file, so look at our file only. */
		size_t end = expect(m_load, "file load", 20);
		const char *w = buf + (end > 200 ? end - 200 : 0);
		if (ifind(w, "not found") || ifind(w, "new file")) fail(2, "TURBO could not load %s.PAS", name);
	}

	sendkeys("O");
	expect(m_opts, "options menu", 20);
	sendkeys("C");
	expect(m_comf, "Com-file selected", 20);
	if (endaddr) {
		sendkeys("E");
		expect(m_endp, "End address prompt", 20);
		snprintf(tmp, sizeof tmp, "%s\r", endhex);
		sendkeys(tmp);
		expect(m_endset, "End address set", 20);
	}
	sendkeys("Q");
	expect(m_menu, "main menu after options", 20);

	sendkeys("C");
	expect(m_compiling, "start of compile", 20);

	/* End of compile: the prompt after the Data line, or an error. */
	{
		double limit = now() + 120;
		for (;;) {
			const char *a, *b;
			if ((b = m_error(buf + pos, &a)) != NULL) {
				char msg[300];
				size_t n = (size_t)(b - a);
				const char *tail = " Press <ESC>";
				if (n >= strlen(tail)) n -= strlen(tail);
				if (n >= sizeof msg) n = sizeof msg - 1;
				memcpy(msg, a, n);
				msg[n] = 0;
				fail(1, "%s in %s", msg, base);
			}
			if (m_data(buf + pos, NULL)) break;
			more(limit, "end of compile");
		}
	}

	sendkeys("Q");
	close_input();
	/* Wait for TURBO to end (end of output), bounded by the deadline. */
	for (;;) {
		char tmp2[256];
		if (now() >= deadline) fail(2, "timeout waiting for TURBO to quit");
		if (read_some(tmp2, sizeof tmp2, 200) < 0) break;
	}
	wait_child();

	char made[1300];
	if (!file_exists(dir, result, made, sizeof made)) fail(2, "compile finished but no %s was written", result);
	if (out) {
		if (strcmp(made, out) != 0 && move_file(made, out)) fail(2, "cannot move %s to %s", made, out);
	} else {
		/* Default: the lower case name next to the source. */
		char want[1300];
		snprintf(want, sizeof want, "%s%c%.*s.com", dir, PATHSEP, (int)nl, base);
		if (strcmp(made, want) != 0 && move_file(made, want)) fail(2, "cannot rename %s", made);
	}
	return 0;
}
