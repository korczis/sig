defmodule Sig.Telemetry.VM do
  @moduledoc """
  🖥️ **ERLANG VM DASHBOARD PAGE**

  Complete Erlang VM monitoring dashboard with comprehensive system metrics:
  - Memory usage and allocation patterns
  - Process and atom management
  - Scheduler and CPU utilization
  - Garbage collection performance
  - System resource monitoring
  - Performance bottleneck detection
  """

  import TelemetryUI.Metrics

  @doc """
  Returns essential VM dashboard metrics for a dedicated page.
  """
  def metrics do
    memory_metrics() ++
      process_metrics() ++
      scheduler_metrics() ++
      system_info_metrics()
  end

  # Essential memory monitoring
  defp memory_metrics do
    [
      last_value("vm.memory.total",
        description: "Total VM Memory",
        ui_options: [unit: " MB"]
      ),
      value_over_time("vm.memory.total",
        description: "Memory Usage Over Time",
        ui_options: [unit: " MB"]
      ),
      last_value("vm.memory.processes",
        description: "Process Memory",
        ui_options: [unit: " MB"]
      ),
      last_value("vm.memory.system",
        description: "System Memory",
        ui_options: [unit: " MB"]
      ),
      last_value("vm.memory.atom",
        description: "Atom Memory",
        ui_options: [unit: " KB"]
      ),
      last_value("vm.memory.binary",
        description: "Binary Memory",
        ui_options: [unit: " MB"]
      )
    ]
  end

  # Essential process monitoring
  defp process_metrics do
    [
      last_value("vm.system_counts.process_count",
        description: "Active Processes"
      ),
      value_over_time("vm.system_counts.process_count",
        description: "Process Count Over Time"
      ),
      last_value("vm.system_counts.process_limit",
        description: "Process Limit"
      ),
      last_value("vm.system_counts.atom_count",
        description: "Atom Count"
      ),
      last_value("vm.system_counts.port_count",
        description: "Port Count"
      )
    ]
  end

  # Essential scheduler monitoring
  defp scheduler_metrics do
    [
      last_value("vm.system_info.schedulers",
        description: "Scheduler Threads"
      ),
      last_value("vm.system_info.schedulers_online",
        description: "Online Schedulers"
      ),
      last_value("vm.total_run_queue_lengths.total",
        description: "Total Run Queue Length"
      ),
      last_value("vm.total_run_queue_lengths.cpu",
        description: "CPU Run Queue Length"
      ),
      value_over_time("vm.total_run_queue_lengths.total",
        description: "Run Queue Length Over Time"
      )
    ]
  end

  # Essential system information
  defp system_info_metrics do
    [
      last_value("vm.system_info.otp_release",
        description: "OTP Release Version"
      ),
      last_value("vm.system_info.logical_processors",
        description: "Logical Processors"
      ),
      last_value("vm.system_info.uptime",
        description: "VM Uptime",
        ui_options: [unit: " hours"]
      )
    ]
  end
end
