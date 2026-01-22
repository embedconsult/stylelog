require "colorize"

module StyleLog
  # Configuration
  LOG_WINDOW_SIZE = 4

  module Event
    record Start, id : String, name : String
    record Info, message : String          # <--- NEW: Permanent message
    record Log, id : String, line : String # <--- Updates the rolling window
    record Done, id : String
    record Stop
  end

  alias AnyEvent = Event::Start | Event::Info | Event::Log | Event::Done | Event::Stop

  class Client
    def initialize(@channel : Channel(AnyEvent))
    end

    def start(id : String, name : String)
      @channel.send(Event::Start.new(id, name))
    end

    # Prints a message that stays in history forever
    def info(message : String)
      @channel.send(Event::Info.new(message))
    end

    # Adds a line to the scrolling window for a specific task
    def log(id : String, line : String)
      @channel.send(Event::Log.new(id, line))
    end

    def done(id : String)
      @channel.send(Event::Done.new(id))
    end
  end

  class Renderer
    class TaskState
      property name : String
      property logs : Deque(String) # Efficient Ring Buffer
      property done : Bool = false
      property start_time : Time

      def initialize(@name)
        @start_time = Time.local
        @logs = Deque(String).new(LOG_WINDOW_SIZE)
      end

      def add_log(line : String)
        # Keep only the last N lines
        @logs.shift if @logs.size >= LOG_WINDOW_SIZE
        @logs.push(line)
      end

      def duration_s
        "%.1fs" % (Time.local - @start_time).total_seconds
      end
    end

    def initialize(@channel : Channel(AnyEvent), @io : IO = STDOUT)
      @tasks = Hash(String, TaskState).new
      @lines_printed = 0 # Keeps track of how tall the dynamic footer currently is
      @running = true
    end

    def run
      @io << "\033[?25l" # Hide cursor

      loop do
        break unless @running

        select
        when event = @channel.receive
          handle(event)
        when timeout(0.05.seconds)
          render
        end
      end

      clear_footer
      @io << "\033[?25h" # Restore cursor
    end

    private def handle(event)
      case event
      when Event::Start
        @tasks[event.id] = TaskState.new(event.name)
      when Event::Log
        @tasks[event.id].try &.add_log(event.line)
      when Event::Done
        @tasks[event.id].try &.done = true
      when Event::Info
        # KEY LOGIC: When a permanent message comes in:
        # 1. Erase the current dynamic footer
        # 2. Print the permanent message
        # 3. Reset the footer state so it redraws fresh below
        clear_footer
        @io.puts "=> #{event.message}".colorize.light_green.mode(:bold)
        render # Immediately redraw footer below the new line

      when Event::Stop
        @running = false
      end
    end

    # Moves cursor up and clears everything mapped to the footer
    private def clear_footer
      if @lines_printed > 0
        @io << "\033[#{@lines_printed}A" # Move up
        @io << "\033[0J"                 # Clear from cursor to end of screen
        @lines_printed = 0
      end
    end

    private def render
      # 1. Reset cursor to top of footer
      if @lines_printed > 0
        @io << "\033[#{@lines_printed}A"
      end

      current_lines = 0

      # 2. Render each task
      @tasks.each do |id, task|
        # -- The Header Line --
        @io << "\033[2K" # Clear line

        prefix = "##{id}".colorize.blue
        name = "[#{task.name}]"
        timer = task.duration_s.colorize.dark_gray

        if task.done
          status_icon = "DONE".colorize.dark_gray
          @io.puts "#{prefix} #{name} #{status_icon} #{timer}"
        else
          # Spinner logic
          spinner_chars = "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"
          tick_index = (Time.utc.to_unix_ms // 100 % spinner_chars.size).to_i
          spinner = spinner_chars[tick_index].to_s.colorize.cyan

          @io.puts "#{prefix} #{name} #{spinner} #{timer}"
        end
        current_lines += 1

        # -- The Log Window (Minor Prints) --
        # We allow the logs to be visible until the task is marked Done.
        # Once done, we collapse the logs to keep the UI clean (Docker style).
        unless task.done
          task.logs.each do |log_line|
            @io << "\033[2K" # Clear line
            # Indent and dim the logs
            @io.puts "      #{log_line}".colorize.dark_gray
            current_lines += 1
          end
        end
      end

      # 3. Handle shrinking footprint
      # If we used to take up 10 lines, but now only take 5 (because a task finished
      # and collapsed its logs), we need to clear the leftover lines below.
      if current_lines < @lines_printed
        (current_lines...@lines_printed).each do
          @io.puts "\033[2K" # Print blank lines to overwrite old garbage
        end
        # Move cursor back up to the actual bottom of valid content
        diff = @lines_printed - current_lines
        @io << "\033[#{diff}A"
      end

      @lines_printed = current_lines
    end
  end

  def self.run(io : IO = STDOUT, &)
    channel = Channel(AnyEvent).new
    renderer = Renderer.new(channel, io)
    client = Client.new(channel)

    # Safety nets (CTRL+C)
    Signal::INT.trap { io << "\033[?25h"; exit 1 }

    spawn { renderer.run }

    begin
      yield client
    ensure
      channel.send(Event::Stop.new)
      sleep 0.05.seconds
      io << "\033[?25h" # Restore cursor
      Signal::INT.reset
    end
  end
end
