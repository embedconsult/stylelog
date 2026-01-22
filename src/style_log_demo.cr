require "./style_log"

puts "Initializing Build Process..."

StyleLog.run do |log|
  # We use a WaitGroup or Channel to wait for concurrent fibers
  done = Channel(Nil).new

  # Task 1: Database Migration
  spawn do
    log.start("1", "database")
    log.update("1", "Check connection")
    sleep 1.seconds
    log.update("1", "Migrating schema...")
    sleep 2.seconds
    log.done("1")
    done.send(nil)
  end

  # Task 2: Assets Compilation
  spawn do
    log.start("2", "assets")
    log.update("2", "npm install")
    sleep 0.5.seconds

    # Simulate a stream of logs
    ["building js", "building css", "minifying", "compressing"].each do |step|
      log.log("2", step)
      sleep 0.8.seconds
    end

    log.done("2")
    done.send(nil)
  end

  # Task 3: Docker Build
  spawn do
    log.start("3", "docker")
    10.times do |i|
      log.update("3", "Layer #{i}/10 downloading...")
      sleep 0.3.seconds
    end
    log.done("3")
    done.send(nil)
  end

  # Wait for all 3 tasks to finish
  3.times { done.receive }
end # StyleLog automatically cleans up here

puts "All tasks finished successfully."
