pipeline "Disney Movie Collector Mailpit Demo" do
  source "https://en.wikipedia.org/wiki/List_of_Walt_Disney_Animation_Studios_films"
  extract "table.wikitable", index: 0, rows: "tr"
  field :title, selector: "th:nth-child(1)"
  field :url, selector: "th:nth-child(1) a", attribute: "href", type: :url
  filter { |movie| !movie.title.to_s.empty? }
  save_to :sqlite, path: "data/mail_demo.sqlite3", table: "movies", unique_field: :url
  export :json, path: "output/mail_demo/movies.json"
  export :csv, path: "output/mail_demo/movies.csv"
  export :yaml, path: "output/mail_demo/movies.yaml"
  archive path: "output/mail_demo/movies.zip"
  email_archive to: "student@example.test", from: "collector@example.test",
                subject: "Результати Disney Movie Collector",
                smtp: { address: "127.0.0.1", port: 1025, domain: "localhost",
                        tls: "none", authentication: "none", open_timeout: 5, read_timeout: 10 }
end
