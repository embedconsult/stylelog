require "colorize"

module StyleLog
  # ==========================================
  # 1. Protocol / Events
  # ==========================================
  module Event
    record Start, id : String, name : String
    record Update, id : String, status : String
    record Log, id : String, line : String
    record Complete, id : String
    record Stop # Signal to stop the renderer
  end

  alias AnyEvent = Event::Start | Event::Update | Event::Log | Event::Complete | Event::Stop

  # ==========================================
  # 2. The Client (Producer)
  # ==========================================
  # This is the object yielded to your block.
  # It allows your code to send updates safely.
  class Client
    def initialize(@channel : Channel(AnyEvent))
    end

    def start(id : String, name : String)
      @channel.send(Event::Start.new(id, name))
    end

    def update(id : String, status : String)
      @channel.send(Event::Update.new(id, status))
    end

    # Useful for piping raw stdout lines from subprocesses
    def log(id : String, line : String)
      @channel.send(Event::Log.new(id, line))
    end

    def done(id : String)
      @channel.send(Event::Complete.new(id))
    end
  end

  # ==========================================
  # 3. The Renderer (Consumer)
  # ==========================================
  class Renderer
    private class TaskState
      property name : String
      property status : String
      property start_time : Time
      property done : Bool = false

      def initialize(@name)
        @status = "Pending"
        @start_time = Time.local
      end

      def duration_s
        "%.1fs" % (Time.local - @start_time).total_seconds
      end
    end

    def initialize(@channel : Channel(AnyEvent), @io : IO = STDOUT)
      @tasks = Hash(String, TaskState).new
      @lines_printed = 0
      @running = true
    end

    def run
      @io << "\033[?25l" # Hide cursor

      loop do
        break unless @running

        # Prioritize processing events, render periodically
        select
        when event = @channel.receive
          handle(event)
        when timeout(0.05.seconds)
          render
        end
      end

      # Final cleanup
      render
      @io << "\033[?25h" # Show cursor
    end

    private def handle(event)
      case event
      when Event::Start    then @tasks[event.id] = TaskState.new(event.name)
      when Event::Update   then @tasks[event.id].try { |t| t.status = event.status }
      when Event::Log      then @tasks[event.id].try { |t| t.status = event.line }
      when Event::Complete then @tasks[event.id].try { |t| t.done = true; t.status = "Done" }
      when Event::Stop     then @running = false
      end
    end

    private def render
      # Move cursor up
      if @lines_printed > 0
        @io << "\033[#{@lines_printed}A"
      end

      current_lines = 0

      @tasks.each do |id, task|
        # Clear line
        @io << "\033[2K"

        # Styling
        prefix = "##{id}".colorize.blue
        name = "[#{task.name}]"

        if task.done
          icon = "DONE".colorize.dark_gray
          status = task.status.colorize.dark_gray
        else
          spinner_chars = "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"
          tick = (Time.utc.to_unix_ms // 100 % spinner_chars.size).to_i
          icon = spinner_chars[tick].to_s.colorize.cyan
          status = task.status
        end

        # Truncate long status lines
        status_str = status.to_s
        if status_str.size > 45
          status_str = status_str[0..42] + "..."
        end

        @io.puts "#{prefix} #{name} #{icon} #{status_str} #{task.duration_s.colorize.dark_gray}"
        current_lines += 1
      end

      @lines_printed = current_lines
    end
  end

  # ==========================================
  # 4. Public API
  # ==========================================
  def self.run(io : IO = STDOUT)
    channel = Channel(AnyEvent).new
    renderer = Renderer.new(channel, io)
    client = Client.new(channel)

    # 1. Capture Ctrl+C (SIGINT)
    # If the user cancels the build, we MUST restore the cursor before exiting.
    Signal::INT.trap do
      restore_cursor(io)
      exit 1
    end

    # 2. Safety net for unhandled exceptions or instant exits
    at_exit do
      restore_cursor(io)
    end

    spawn do
      hide_cursor(io)
      renderer.run
    end

    begin
      yield client
    rescue ex
      # If the user code crashes, we print the error but ensure cleanup happens below
      restore_cursor(io)
      raise ex
    ensure
      # 3. Normal Cleanup
      # Tell renderer to stop
      channel.send(Event::Stop.new)
      
      # Give the renderer fiber a tiny moment to print the final state
      sleep 0.01.seconds
      
      # FORCE restore cursor in the main thread.
      # We do not rely solely on the renderer fiber doing it, 
      # because the main thread might exit before the fiber processes the message.
      restore_cursor(io)
      
      # Reset Signal trap to default (optional, good manners)
      Signal::INT.reset
    end
  end

  # We extract the cursor logic to a helper to reuse it easily
  private def self.restore_cursor(io : IO = STDOUT)
    io << "\033[?25h"
  end

  private def self.hide_cursor(io : IO = STDOUT)
    io << "\033[?25l"
  end
end
