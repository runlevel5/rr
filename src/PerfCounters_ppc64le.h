/* -*- Mode: C++; tab-width: 8; c-basic-offset: 2; indent-tabs-mode: nil; -*- */
// This file is included from PerfCounters.cc

/**
 * PPC64LE CPU identification via PVR (Processor Version Register).
 *
 * PVR format: bits 31-16 = version, bits 15-0 = revision.
 * We read PVR from /proc/cpuinfo "revision" line which has format:
 *   "X.Y (pvr VVVV RRRR)"
 * where VVVV = version (hex), RRRR = revision (hex).
 *
 * PVR versions:
 *   0x004b = POWER8
 *   0x004c = POWER8NVL
 *   0x004d = POWER8E
 *   0x004e = POWER9
 *   0x0080 = POWER10
 *   0x0082 = POWER11
 *
 * PMU events for rr ticks (taken branches):
 *   POWER8:  PM_BR_TAKEN_CMPL = 0x10012 (PMC1 constraint)
 *   POWER9:  PM_BR_TAKEN_CMPL = 0x200fa
 *   POWER10: PM_BR_TAKEN_CMPL = 0x200fa
 */

struct CPUID {
  uint16_t pvr_version = 0;
  uint16_t pvr_revision = 0;
  operator bool() const
  {
    return pvr_version != 0;
  }
  bool operator==(const CPUID &other) const
  {
    return pvr_version == other.pvr_version;
  }
  bool operator!=(const CPUID &other) const
  {
    return !(*this == other);
  }
};
static std::ostream &operator<<(std::ostream &stm, const CPUID &cpuid)
{
  stm << std::hex << "pvr_version: 0x" << cpuid.pvr_version
      << ", pvr_revision: 0x" << cpuid.pvr_revision;
  return stm;
}

/**
 * Return the detected, known microarchitecture of this CPU, or don't
 * return; i.e. never return UnknownCpu.
 */
static CpuMicroarch compute_cpu_microarch(const CPUID &cpuid) {
  switch (cpuid.pvr_version) {
  case 0x004b: // POWER8
  case 0x004c: // POWER8NVL
  case 0x004d: // POWER8E
    return IBMPower8;
  case 0x004e: // POWER9
    return IBMPower9;
  case 0x0080: // POWER10
    return IBMPower10;
  }
  CLEAN_FATAL() << "Unknown PPC64LE CPU type " << cpuid;
  return UnknownCpu; // not reached
}

/**
 * Parse PVR from /proc/cpuinfo. Each CPU block has a line like:
 *   revision	: 2.3 (pvr 004e 1203)
 */
static vector<CPUInfo> compute_cpus_info() {
  vector<CPUInfo> result;
  std::ifstream file("/proc/cpuinfo");
  if (!file) {
    CLEAN_FATAL() << "Failed to open /proc/cpuinfo";
  }

  CPUID first_cpuid;
  bool first_set = false;
  bool single_uarch = true;
  int cpu_count = 0;

  for (std::string line; std::getline(file, line);) {
    // Look for "revision" lines containing "pvr"
    auto pvr_pos = line.find("pvr ");
    if (pvr_pos == std::string::npos) {
      continue;
    }
    // Parse "pvr XXXX YYYY"
    pvr_pos += 4; // skip "pvr "
    char *end;
    unsigned long version = std::strtoul(line.c_str() + pvr_pos, &end, 16);
    // Skip whitespace
    while (*end == ' ') end++;
    unsigned long revision = std::strtoul(end, &end, 16);

    CPUID cpuid;
    cpuid.pvr_version = (uint16_t)version;
    cpuid.pvr_revision = (uint16_t)revision;

    if (!first_set) {
      first_cpuid = cpuid;
      first_set = true;
    } else if (cpuid != first_cpuid) {
      single_uarch = false;
    }

    cpu_count++;
    if (!single_uarch) {
      // Need per-CPU entries
      result.push_back({compute_cpu_microarch(cpuid), PERF_TYPE_RAW});
    }
  }

  if (cpu_count == 0) {
    CLEAN_FATAL() << "Failed to read PVR from /proc/cpuinfo";
  }

  if (single_uarch) {
    result.push_back({compute_cpu_microarch(first_cpuid), PERF_TYPE_RAW});
  }

  return result;
}

static void arch_check_restricted_counter() {
  if (!Flags::get().suppress_environment_warnings) {
    fprintf(stderr,
            "Your CPU supports only one performance counter.\n"
            "Recording may not work reliably with only one counter.\n"
            "Please check your kernel configuration for PMU support.\n");
  }
}

static bool always_recreate_counters(
    __attribute__((unused)) const perf_event_attrs &perf_attr) {
  // PPC64LE has a PERF_EVENT_IOC_PERIOD bug where changing the period from
  // small to large causes one spurious overflow signal at the old period.
  // This creates a cascade during replay: each spurious signal stops the task,
  // restarts the counter (triggering another spurious signal), losing ticks
  // at each restart. Recreating counters from scratch avoids IOC_PERIOD entirely.
  return true;
}

static void check_for_arch_bugs(
    __attribute__((unused)) perf_event_attrs &perf_attr) {
  // No known PPC64LE-specific PMU bugs to check for yet.
}

static void post_init_pmu_uarchs(
    __attribute__((unused)) std::vector<PmuConfig> &pmu_uarchs) {
  // PPC64LE uses PERF_TYPE_RAW directly, no per-PMU type resolution needed.
  // The kernel's powerpc PMU driver handles raw event encoding natively.
}

template <>
void PerfCounters::reset_arch_extras<PPC64LEArch>(
    __attribute__((unused)) int pmu_index) {
  // No extra counters needed for PPC64LE currently.
  // PPC64LE does not have LL/SC atomics that need separate detection
  // (PPC uses lwarx/stwcx which the kernel handles differently).
}
