require "rake/testtask"

desc "Run Disney Movie Collector"
task :run do
  ruby "main.rb"
end

desc "Run Disney Movie Collector using DSL"
task :dsl do
  ruby "additional/dsl_main.rb"
end

desc "Run Disney Movie Collector asynchronously with status updates"
task :run_async do
  ruby "main.rb", "--async"
end

desc "Run the DSL pipeline asynchronously with status updates"
task :dsl_async do
  ruby "additional/dsl_main.rb", "--async"
end

desc "Process queued archive emails with Sidekiq (stop with Ctrl+C)"
task :worker do
  ruby "additional/worker.rb"
end

desc "Queue an existing ZIP for local Mailpit: rake mail_demo[output/demo_results.zip]"
task :mail_demo, [:path] do |_task, args|
  ruby "additional/enqueue_archive.rb", args[:path] || "output/demo_results.zip", "additional/config/settings_mailpit.yml"
end

Rake::TestTask.new(:test) do |t|
  t.libs << "lib"
  t.pattern = "{test,additional/test}/**/*_test.rb"
end

desc "Run all tests including integration with local MongoDB"
task :test_mongodb do
  ENV["MONGODB_TEST_URI"] ||= "mongodb://127.0.0.1:27018"
  Rake::Task[:test].invoke
end

desc "Run all tests including MongoDB and Redis background mail integration"
task :test_all do
  ENV["MONGODB_TEST_URI"] ||= "mongodb://127.0.0.1:27018"
  ENV["BACKGROUND_TEST_REDIS_URL"] ||= "redis://127.0.0.1:6380/15"
  ENV["BACKGROUND_TEST_MAILPIT_URL"] ||= "http://127.0.0.1:8025"
  Rake::Task[:test].invoke
end

task default: :run
