require "./style_log"

log = StyleLog.new

log.puts "Starting Engine..."
done = Channel(Nil).new

# 1. A fast noisy task (Simulating compiling)
spawn do
  task1 = log.start("Starting Compilation Phase") # Permanent Message

  1.upto(30) do |i|
    # This will scroll rapidly, keeping only the last 4 lines visible
    task1.output.puts("Compiling module_#{i}.o")
    sleep 0.1.seconds
  end

  task1.done # Logs collapse, task turns grey
  done.send(nil)
end

# 2. A slow task (Simulating download)
spawn do
  sleep 0.5.seconds
  task2 = log.start("Downloading Large File")

  1.upto(5) do |i|
    task2.output.puts("Downloading chunk #{i}/5 (25MB)")
    sleep 0.8.seconds
  end

  task2.done("Download Complete")
  done.send(nil)
end

# Wait for both
2.times { done.receive }

# 3. One-off log
log.puts("Checking dependencies...")

# 4: Automatic Process IO
# log.start returns the handle immediately
task = log.start("Installing Shards")

# Pass the handle's IO adapters directly to the system process
status = Process.run(
  "shards",
  ["install"],
  output: task.output,
  error: task.error
)

if status.success?
  task.done
else
  task.fail("Shards install returned #{status.exit_code}")
end

# 5: Manual Usage (Simulated)
task5 = log.start("Compiling assets")

# Simulate a noisy output
10.times do |i|
  task5.output.puts "Compiling file_#{i}.cr"
  task5.error.puts "Warning: asset #{i} is large" if i % 3 == 0
  sleep 0.2.seconds
end

task5.done

log.puts "All operations finished."
