module confinement

import os

#include <windows.h>

const job_object_extended_limit_info = 9
const job_object_limit_kill_on_job_close = u32(0x00002000)
const process_all_access_win = u32(0x001f0fff)

@[typedef]
struct C.JOBOBJECT_BASIC_LIMIT_INFORMATION {
mut:
	PerProcessUserTimeLimit i64
	PerJobUserTimeLimit     i64
	LimitFlags              u32
	MinimumWorkingSetSize   uint
	MaximumWorkingSetSize   uint
	ActiveProcessLimit      u32
	Affinity                uint
	PriorityClass           u32
	SchedulingClass         u32
}

@[typedef]
struct C.IO_COUNTERS {
mut:
	ReadOperationCount  u64
	WriteOperationCount u64
	OtherOperationCount u64
	ReadTransferCount   u64
	WriteTransferCount  u64
	OtherTransferCount  u64
}

@[typedef]
struct C.JOBOBJECT_EXTENDED_LIMIT_INFORMATION {
mut:
	BasicLimitInformation C.JOBOBJECT_BASIC_LIMIT_INFORMATION
	IoInfo                C.IO_COUNTERS
	ProcessMemoryLimit    uint
	JobMemoryLimit        uint
	PeakProcessMemoryUsed uint
	PeakJobMemoryUsed     uint
}

fn C.CreateJobObjectW(lpJobAttributes voidptr, lpName &u16) voidptr
fn C.SetInformationJobObject(hJob voidptr, JobObjectInformationClass int, lpJobObjectInformation voidptr, cbJobObjectInformationLength u32) bool
fn C.AssignProcessToJobObject(hJob voidptr, hProcess voidptr) bool
fn C.TerminateJobObject(hJob voidptr, uExitCode u32) bool
fn C.TerminateProcess(hProcess voidptr, uExitCode u32) bool
fn C.OpenProcess(dwDesiredAccess u32, bInheritHandle bool, dwProcessId u32) voidptr
fn C.GetCurrentProcess() voidptr
fn C.CloseHandle(hObject voidptr) bool
fn C.GetLastError() u32

// platform_capabilities reports Windows Job Object and restricted-token support.
fn platform_capabilities() ConfinementCapabilities {
	return ConfinementCapabilities{
		os:                     'windows'
		process_groups:         true
		job_objects:            true
		restricted_token:       true
		app_container_strategy: 'win32_job_kill_on_close+restricted_token+appcontainer_optional'
	}
}

// platform_terminate_process_group terminates the Windows process identified by `pgid`
// via `OpenProcess` + `TerminateProcess` fallback.
fn platform_terminate_process_group(pgid int) ! {
	proc := C.OpenProcess(process_all_access_win, false, u32(pgid))
	if isnil(proc) {
		return error('vulpi.plugins.confinement: OpenProcess(${pgid}) failed: win32 error ${C.GetLastError()}')
	}
	defer { C.CloseHandle(proc) }
	if !C.TerminateProcess(proc, 1) {
		return error('vulpi.plugins.confinement: TerminateProcess(${pgid}) failed: win32 error ${C.GetLastError()}')
	}
}

// platform_apply_current_process binds the calling process into a Windows Job
// Object configured with `JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE` and optional
// memory/process limits.
fn platform_apply_current_process(policy ConfinementPolicy) !ConfinementReport {
	job := C.CreateJobObjectW(unsafe { nil }, unsafe { nil })
	if isnil(job) {
		if policy.mandatory {
			return error('vulpi.plugins.confinement: CreateJobObjectW failed: win32 error ${C.GetLastError()}')
		}
		return ConfinementReport{
			os: 'windows'
		}
	}
	mut info := C.JOBOBJECT_EXTENDED_LIMIT_INFORMATION{}
	info.BasicLimitInformation.LimitFlags = job_object_limit_kill_on_job_close
	if policy.max_memory_bytes > 0 {
		info.BasicLimitInformation.LimitFlags |= u32(0x00000100)
		info.ProcessMemoryLimit = uint(policy.max_memory_bytes)
	}
	if policy.max_processes > 0 {
		info.BasicLimitInformation.LimitFlags |= u32(0x00000008)
		info.BasicLimitInformation.ActiveProcessLimit = u32(policy.max_processes)
	}
	if !C.SetInformationJobObject(job, job_object_extended_limit_info, &info, u32(sizeof(C.JOBOBJECT_EXTENDED_LIMIT_INFORMATION))) {
		err_code := C.GetLastError()
		C.CloseHandle(job)
		if policy.mandatory {
			return error('vulpi.plugins.confinement: SetInformationJobObject failed: win32 error ${err_code}')
		}
		return ConfinementReport{
			os: 'windows'
		}
	}
	if !C.AssignProcessToJobObject(job, C.GetCurrentProcess()) {
		err_code := C.GetLastError()
		C.CloseHandle(job)
		if policy.mandatory {
			return error('vulpi.plugins.confinement: AssignProcessToJobObject failed: win32 error ${err_code}')
		}
		return ConfinementReport{
			os: 'windows'
		}
	}
	return ConfinementReport{
		os:               'windows'
		enforced_rlimits: policy.max_memory_bytes > 0 || policy.max_processes > 0
		isolated_pgid:    os.getpid()
	}
}
