#ifndef VULPI_SIDECAR_RUNNER_WINDOWS_H
#define VULPI_SIDECAR_RUNNER_WINDOWS_H

#if defined(_WIN32)

#include <windows.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef struct VulpiSidecarWinSpawnResult {
	int pid;
	void *process_handle;
	void *job_handle;
	void *stdin_handle;
	void *stdout_handle;
	void *stderr_handle;
	char err_msg[256];
} VulpiSidecarWinSpawnResult;

static int vulpi_sidecar_win_spawn(
	const wchar_t *app_path,
	wchar_t *cmd_line,
	void *env_block,
	const wchar_t *working_dir,
	int mandatory,
	uint64_t max_memory_bytes,
	uint64_t max_processes,
	uint64_t max_cpu_seconds,
	VulpiSidecarWinSpawnResult *out
) {
	memset(out, 0, sizeof(*out));
	if (app_path == NULL || cmd_line == NULL) {
		snprintf(out->err_msg, sizeof(out->err_msg), "sidecar: invalid Windows spawn configuration");
		return -1;
	}

	SECURITY_ATTRIBUTES sa;
	memset(&sa, 0, sizeof(sa));
	sa.nLength = sizeof(sa);
	sa.bInheritHandle = TRUE;
	sa.lpSecurityDescriptor = NULL;

	HANDLE in_r = NULL, in_w = NULL;
	HANDLE out_r = NULL, out_w = NULL;
	HANDLE err_r = NULL, err_w = NULL;
	if (!CreatePipe(&in_r, &in_w, &sa, 0) ||
		!CreatePipe(&out_r, &out_w, &sa, 0) ||
		!CreatePipe(&err_r, &err_w, &sa, 0)) {
		snprintf(out->err_msg, sizeof(out->err_msg), "sidecar: CreatePipe failed (%lu)", GetLastError());
		if (in_r) CloseHandle(in_r); if (in_w) CloseHandle(in_w);
		if (out_r) CloseHandle(out_r); if (out_w) CloseHandle(out_w);
		if (err_r) CloseHandle(err_r); if (err_w) CloseHandle(err_w);
		return -1;
	}

	SetHandleInformation(in_w, HANDLE_FLAG_INHERIT, 0);
	SetHandleInformation(out_r, HANDLE_FLAG_INHERIT, 0);
	SetHandleInformation(err_r, HANDLE_FLAG_INHERIT, 0);

	HANDLE job = CreateJobObjectW(NULL, NULL);
	if (job == NULL) {
		DWORD e = GetLastError();
		CloseHandle(in_r); CloseHandle(in_w);
		CloseHandle(out_r); CloseHandle(out_w);
		CloseHandle(err_r); CloseHandle(err_w);
		snprintf(out->err_msg, sizeof(out->err_msg), "confinement: CreateJobObjectW failed (%lu)", e);
		return -1;
	}

	JOBOBJECT_EXTENDED_LIMIT_INFORMATION jinfo;
	memset(&jinfo, 0, sizeof(jinfo));
	jinfo.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
	if (max_memory_bytes > 0) {
		jinfo.BasicLimitInformation.LimitFlags |= JOB_OBJECT_LIMIT_PROCESS_MEMORY;
		jinfo.ProcessMemoryLimit = (SIZE_T)max_memory_bytes;
	}
	if (max_processes > 0) {
		jinfo.BasicLimitInformation.LimitFlags |= JOB_OBJECT_LIMIT_ACTIVE_PROCESS;
		jinfo.BasicLimitInformation.ActiveProcessLimit = (DWORD)max_processes;
	}
	if (max_cpu_seconds > 0) {
		jinfo.BasicLimitInformation.LimitFlags |= JOB_OBJECT_LIMIT_PROCESS_TIME;
		jinfo.BasicLimitInformation.PerProcessUserTimeLimit.QuadPart = (LONGLONG)max_cpu_seconds * 10000000LL;
	}
	if (!SetInformationJobObject(job, JobObjectExtendedLimitInformation, &jinfo, sizeof(jinfo))) {
		DWORD e = GetLastError();
		if (mandatory) {
			CloseHandle(job);
			CloseHandle(in_r); CloseHandle(in_w);
			CloseHandle(out_r); CloseHandle(out_w);
			CloseHandle(err_r); CloseHandle(err_w);
			snprintf(out->err_msg, sizeof(out->err_msg), "confinement: SetInformationJobObject failed (%lu)", e);
			return -1;
		}
	}

	STARTUPINFOW si;
	PROCESS_INFORMATION pi;
	memset(&si, 0, sizeof(si));
	memset(&pi, 0, sizeof(pi));
	si.cb = sizeof(si);
	si.dwFlags = STARTF_USESTDHANDLES;
	si.hStdInput = in_r;
	si.hStdOutput = out_w;
	si.hStdError = err_w;

	DWORD flags = CREATE_SUSPENDED | CREATE_UNICODE_ENVIRONMENT | CREATE_NO_WINDOW;
	if (!CreateProcessW(
			app_path,
			cmd_line,
			NULL,
			NULL,
			TRUE,
			flags,
			env_block,
			working_dir,
			&si,
			&pi)) {
		DWORD e = GetLastError();
		CloseHandle(job);
		CloseHandle(in_r); CloseHandle(in_w);
		CloseHandle(out_r); CloseHandle(out_w);
		CloseHandle(err_r); CloseHandle(err_w);
		snprintf(out->err_msg, sizeof(out->err_msg), "sidecar: CreateProcessW failed (%lu)", e);
		return -1;
	}

	CloseHandle(in_r);
	CloseHandle(out_w);
	CloseHandle(err_w);

	if (!AssignProcessToJobObject(job, pi.hProcess)) {
		DWORD e = GetLastError();
		if (mandatory) {
			TerminateProcess(pi.hProcess, 1);
			CloseHandle(pi.hThread);
			CloseHandle(pi.hProcess);
			CloseHandle(job);
			CloseHandle(in_w);
			CloseHandle(out_r);
			CloseHandle(err_r);
			snprintf(out->err_msg, sizeof(out->err_msg), "confinement: AssignProcessToJobObject failed (%lu)", e);
			return -1;
		}
	}

	if (ResumeThread(pi.hThread) == (DWORD)-1) {
		DWORD e = GetLastError();
		TerminateJobObject(job, 1);
		TerminateProcess(pi.hProcess, 1);
		CloseHandle(pi.hThread);
		CloseHandle(pi.hProcess);
		CloseHandle(job);
		CloseHandle(in_w);
		CloseHandle(out_r);
		CloseHandle(err_r);
		snprintf(out->err_msg, sizeof(out->err_msg), "sidecar: ResumeThread failed (%lu)", e);
		return -1;
	}
	CloseHandle(pi.hThread);

	out->pid = (int)pi.dwProcessId;
	out->process_handle = (void *)pi.hProcess;
	out->job_handle = (void *)job;
	out->stdin_handle = (void *)in_w;
	out->stdout_handle = (void *)out_r;
	out->stderr_handle = (void *)err_r;
	return 0;
}

static int vulpi_sidecar_win_write(void *h, const void *buf, size_t len) {
	if (h == NULL || (buf == NULL && len > 0)) {
		return -1;
	}
	size_t off = 0;
	while (off < len) {
		DWORD chunk = (DWORD)((len - off) > 65536 ? 65536 : (len - off));
		DWORD written = 0;
		if (!WriteFile((HANDLE)h, (const char *)buf + off, chunk, &written, NULL)) {
			return -1;
		}
		if (written == 0) {
			return -1;
		}
		off += (size_t)written;
	}
	return (int)off;
}

static int vulpi_sidecar_win_read(void *h, void *buf, size_t cap) {
	if (h == NULL || buf == NULL || cap == 0) {
		return -1;
	}
	DWORD got = 0;
	if (!ReadFile((HANDLE)h, buf, (DWORD)cap, &got, NULL)) {
		DWORD e = GetLastError();
		if (e == ERROR_BROKEN_PIPE || e == ERROR_HANDLE_EOF) {
			return 0;
		}
		return -1;
	}
	return (int)got;
}

static int vulpi_sidecar_win_wait(void *proc_handle, int *exit_code) {
	if (proc_handle == NULL) {
		return -1;
	}
	WaitForSingleObject((HANDLE)proc_handle, INFINITE);
	DWORD code = 0;
	if (!GetExitCodeProcess((HANDLE)proc_handle, &code)) {
		return -1;
	}
	*exit_code = (int)code;
	return 0;
}

static void vulpi_sidecar_win_terminate_tree(void *job_handle, void *proc_handle) {
	if (job_handle != NULL) {
		TerminateJobObject((HANDLE)job_handle, 1);
	}
	if (proc_handle != NULL) {
		TerminateProcess((HANDLE)proc_handle, 1);
	}
}

static void vulpi_sidecar_win_close_handle(void *h) {
	if (h != NULL) {
		CloseHandle((HANDLE)h);
	}
}

#endif
#endif
