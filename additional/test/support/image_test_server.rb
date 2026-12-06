require "webrick"
require "base64"

module ImageTestServer
  IMAGE_BYTES = Base64.strict_decode64(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
  ).freeze

  def start_image_server
    @requests = Hash.new(0)
    @request_mutex = Mutex.new
    @active_requests = 0
    @max_active_requests = 0
    @image_server = WEBrick::HTTPServer.new(
      BindAddress: "127.0.0.1", Port: 0,
      Logger: WEBrick::Log.new(File::NULL), AccessLog: []
    )
    @base_url = "http://127.0.0.1:#{@image_server.listeners.first.addr[1]}"
    @image_server.mount_proc("/") do |request, response|
      @request_mutex.synchronize do
        @requests[request.path] += 1
        @active_requests += 1
        @max_active_requests = [@max_active_requests, @active_requests].max
      end
      begin
        @image_request_hook&.call(request)
        response["Content-Type"] = "text/html; charset=utf-8"
        case request.path
        when "/movies"
          response.body = File.read("test/fixtures/movies.html")
                              .gsub('href="/wiki/Frozen_II"', 'href="/details/frozen_ii"')
                              .gsub('href="/wiki/Frozen"', 'href="/details/frozen"')
        when "/details/frozen"
          response.body = '<table><tr><td class="infobox-image"><img src="/assets/one/poster.png"></td></tr></table>'
        when "/details/frozen_ii"
          response.body = '<table><tr><td class="infobox-image"><img src="/assets/two/poster.png"></td></tr></table>'
        when "/details/custom"
          response.body = "<img class='poster' data-src='//127.0.0.1:#{@image_server.listeners.first.addr[1]}/assets/one/poster.png'>"
        when "/redirect-details"
          response.status = 302
          response["Location"] = "/catalog/movie"
          response.body = ""
        when "/catalog/movie"
          response.body = '<img class="poster" src="poster.png">'
        when "/no-image", "/not-an-image"
          response.body = "<html><body>No image</body></html>"
        when "/assets/one/poster.png", "/assets/two/poster.png", "/catalog/poster.png"
          response["Content-Type"] = "image/png"
          response.body = IMAGE_BYTES
        when %r{\A/parallel/[a-z]+\.png\z}, "/shared.png"
          sleep 0.05 if request.path == "/shared.png"
          response["Content-Type"] = "image/png"
          response.body = IMAGE_BYTES
        when "/empty.png"
          response["Content-Type"] = "image/png"
          response.body = ""
        when "/slow.png"
          sleep 0.2
          response["Content-Type"] = "image/png"
          response.body = IMAGE_BYTES
        else
          response.status = 404
          response.body = "Not found"
        end
      ensure
        @request_mutex.synchronize { @active_requests -= 1 }
      end
    end
    @image_server_thread = Thread.new { @image_server.start }
  end

  def stop_image_server
    @image_server&.shutdown
    @image_server_thread&.join(2)
  end

  def image_request_stats
    @request_mutex.synchronize do
      { active: @active_requests, max_active: @max_active_requests, counts: @requests.dup }
    end
  end
end
