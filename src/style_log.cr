require "colorize"

class StyleLog
  # A mutex to ensure multiple fibers don't print half-lines over each other
  @io_mutex = Mutex.new

  # 1. Top-level logging method (e.g. log.puts "Starting...")
  def puts(message : String)
    @io_mutex.synchronize do
      STDOUT.puts message
    end
  end

  # 2. Start a new task, returning a handle
  def start(label : String) : TaskHandle
    TaskHandle.new(label, @io_mutex)
  end

  class TaskHandle
    getter output : IO
    getter error : IO

    # Configuration for the "window" of lines to keep
    MAX_HISTORY = 4

    def initialize(@label : String, @main_mutex : Mutex)
      @buffer = Deque(String).new(MAX_HISTORY)
      @lines_printed = 0
      @active = true

      # Create the pipes: User writes to 'write', we read from 'read'
      out_read, @output = IO.pipe
      err_read, @error = IO.pipe

      # Print the initial "Waiting" header
      @main_mutex.synchronize do
        STDOUT.puts "  " + "WAIT".colorize(:light_magenta).mode(:bold).to_s + "  #{@label}..."
      end

      # Spawn background listeners to handle the streaming IO
      spawn_listener(out_read, :dark_gray)
      spawn_listener(err_read, :light_red)
    end

    # Handle success: .done or .done("Message")
    def done(message : String? = nil)
      finish_task(:dark_gray, "DONE", message)
    end

    # Handle failure: .fail or .fail("Reason")
    def fail(message : String? = nil)
      finish_task(:red, "FAIL", message)
    end

    # RENAMED from 'finalize' to 'finish_task' to avoid GC collision
    private def finish_task(color : Symbol, status : String, message : String?)
      # Close pipes so the listeners naturally exit
      @output.close unless @output.closed?
      @error.close unless @error.closed?

      @main_mutex.synchronize do
        return unless @active
        @active = false

        # 1. Erase the transient "scrolling" lines
        clear_transient_lines

        # 2. Print the final permanent state
        final_msg = message ? ": #{message}" : ""
        STDOUT.puts "  " + status.colorize(color).mode(:bold).to_s + "  #{@label}#{final_msg}".colorize(color).to_s
      end
    end

    private def spawn_listener(reader : IO::FileDescriptor, color : Symbol)
      spawn do
        begin
          reader.each_line do |line|
            update_display(line, color)
          end
        rescue
          # Pipe closed or task ended
        ensure
          reader.close
        end
      end
    end

    private def update_display(line : String, color : Symbol)
      @main_mutex.synchronize do
        return unless @active

        # Add to history buffer
        formatted_line = "      #{line}".colorize(color).to_s
        if @buffer.size >= MAX_HISTORY
          @buffer.shift
        end
        @buffer.push(formatted_line)

        redraw
      end
    end

    private def redraw
      # If we previously printed lines, move cursor up to overwrite them
      if @lines_printed > 0
        print "\033[#{@lines_printed}A"
      end

      # Print current buffer
      @buffer.each do |buffered_line|
        print "\033[K" # Clear the line content
        STDOUT.puts buffered_line
      end

      @lines_printed = @buffer.size
    end

    private def clear_transient_lines
      if @lines_printed > 0
        # Move up
        print "\033[#{@lines_printed}A"
        # Clear each line visually
        @lines_printed.times do
          print "\033[K"
          STDOUT.puts ""
        end
        # Move back up to the "start" of the transient area
        print "\033[#{@lines_printed}A"
      end
    end
  end
end
