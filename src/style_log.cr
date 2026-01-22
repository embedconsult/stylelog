require "colorize"

class StyleLog
  # We track all active tasks so we can render them in the footer
  @active_tasks = [] of TaskHandle
  @mutex = Mutex.new

  # How many lines of text are currently in the footer (bottom of screen)
  @footer_height = 0

  # 1. Top-level logging (Permanent History)
  def puts(message : String)
    @mutex.synchronize do
      clear_footer
      STDOUT.puts message
      render_footer
    end
  end

  # 2. Start a task (Adds to Footer)
  def start(label : String) : TaskHandle
    task = TaskHandle.new(label, self)
    @mutex.synchronize do
      clear_footer
      @active_tasks << task
      render_footer
    end
    task
  end

  # Called by a TaskHandle when it has new output or changes state
  def request_redraw
    @mutex.synchronize do
      # Optimization: In a real app, you might throttle this to 60fps
      # to prevent flickering on ultra-fast outputs.
      clear_footer
      render_footer
    end
  end

  # Called by a TaskHandle when it finishes
  def promote_task(task : TaskHandle, final_line : String)
    @mutex.synchronize do
      clear_footer

      # 1. Remove from active footer list
      @active_tasks.delete(task)

      # 2. Print the permanent "DONE" line to history
      STDOUT.puts final_line

      # 3. Redraw the footer with whatever tasks are left
      render_footer
    end
  end

  # --- Rendering Logic ---

  private def clear_footer
    if @footer_height > 0
      # Move cursor up to the start of the footer
      print "\033[#{@footer_height}A"
      # Clear everything below the cursor
      print "\033[J"
      @footer_height = 0
    end
  end

  private def render_footer
    @active_tasks.each do |task|
      # Render the header
      STDOUT.puts "  " + "WAIT".colorize(:light_magenta).mode(:bold).to_s + "  #{task.label}..."
      @footer_height += 1

      # Render the last N lines of output
      task.buffer.each do |line|
        STDOUT.puts line
        @footer_height += 1
      end
    end
  end

  # --- Task Handle ---

  class TaskHandle
    getter output : IO
    getter error : IO
    getter label : String
    getter buffer : Deque(String)

    MAX_HISTORY = 4

    def initialize(@label : String, @parent : StyleLog)
      @buffer = Deque(String).new(MAX_HISTORY)
      @active = true

      out_read, @output = IO.pipe
      err_read, @error = IO.pipe

      spawn_listener(out_read, :dark_gray)
      spawn_listener(err_read, :light_red)
    end

    def done(message : String? = nil)
      finish(:dark_gray, "DONE", message)
    end

    def fail(message : String? = nil)
      finish(:red, "FAIL", message)
    end

    private def finish(color : Symbol, status : String, message : String?)
      return unless @active
      @active = false

      # Close pipes
      @output.close unless @output.closed?
      @error.close unless @error.closed?

      # Construct the final string
      final_msg = message ? ": #{message}" : ""
      final_string = "  " + status.colorize(color).mode(:bold).to_s + "  #{@label}#{final_msg}".colorize(color).to_s

      # Tell parent to move us from Footer -> History
      @parent.promote_task(self, final_string)
    end

    private def spawn_listener(reader : IO, color : Symbol)
      spawn do
        begin
          reader.each_line do |line|
            # Format and store the line
            formatted = "      #{line}".colorize(color).to_s

            # We must lock the parent to modify the shared buffer state safely
            # AND to trigger the redraw
            @parent.request_redraw
            update_buffer(formatted)
          end
        rescue
        ensure
          reader.close
        end
      end
    end

    private def update_buffer(line : String)
      # We just call the parent's redraw, but we update our buffer first.
      # Note: We rely on the parent's mutex for thread safety of the UI,
      # but technically the Deque is separate. For strict safety,
      # we can rely on the fact that `request_redraw` locks the UI.

      # However, to be purely safe, let's just make the parent handle the update
      # or lock locally. For this demo, let's keep it simple:

      if @active
        if @buffer.size >= MAX_HISTORY
          @buffer.shift
        end
        @buffer.push(line)
        @parent.request_redraw
      end
    end
  end
end
