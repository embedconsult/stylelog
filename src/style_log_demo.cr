require "./style_log"

puts "Starting Engine..."

StyleLog.run do |log|
  done = Channel(Nil).new

  # 1. A fast noisy task (Simulating compiling)
  spawn do
    log.start("1", "compiler")
    log.info("Starting Compilation Phase") # Permanent Message

    1.upto(30) do |i|
      # This will scroll rapidly, keeping only the last 4 lines visible
      log.log("1", "Compiling module_#{i}.o")
      sleep 0.1.seconds
    end

    log.done("1") # Logs collapse, task turns grey
    done.send(nil)
  end

  # 2. A slow task (Simulating download)
  spawn do
    sleep 0.5.seconds
    log.start("2", "downloader")

    1.upto(5) do |i|
      log.log("2", "Downloading chunk #{i}/5 (25MB)")
      sleep 0.8.seconds
    end

    log.info("Download Complete") # Permanent Message
    log.done("2")
    done.send(nil)
  end

  # Wait for both
  2.times { done.receive }
end

puts "All operations finished."
