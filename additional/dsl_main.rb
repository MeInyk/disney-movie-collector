require "./lib/web_data_collector"

def pipeline(name, &block)
  definition = WebDataCollector::Dsl::Pipeline.new(name)

  definition.instance_exec(&block)

  runner = WebDataCollector::Dsl::Runner.new(definition)
  if ARGV.include?("--async")
    WebDataCollector::AsyncConsole.wait(runner.run_async)
  else
    runner.run
  end
end

begin
  pipeline_path = ARGV.find { |argument| argument != "--async" } || "additional/pipelines/disney_movies.rb"

  unless File.file?(pipeline_path)
    raise ArgumentError, "Pipeline file not found: #{pipeline_path}"
  end

  load File.expand_path(pipeline_path)

rescue StandardError, SyntaxError => e
  warn "DSL execution failed: #{e.message}"
  exit 1
end
