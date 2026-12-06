pipeline "Disney Movie Collector (MongoDB)" do
  source "https://en.wikipedia.org/wiki/List_of_Walt_Disney_Animation_Studios_films"

  extract "table.wikitable", index: 0, rows: "tr"

  field :title, selector: "th:nth-child(1)"
  field :release_date, selector: "td:nth-child(2)"
  field :directors, selector: "td:nth-child(3)"
  field :writers, selector: "td:nth-child(4)"
  field :based_on, selector: "td:nth-child(5)"
  field :producers, selector: "td:nth-child(6)"
  field :composers, selector: "td:nth-child(7)"
  field :url, selector: "th:nth-child(1) a", attribute: "href", type: :url

  filter do |movie|
    !movie.title.to_s.empty?
  end

  save_to :mongodb, uri: "mongodb://127.0.0.1:27018",
                    name: "disney_movies",
                    collection: "movies",
                    unique_field: :url,
                    timeout: 5

  download_images directory: "output/mongodb/images", selector: ".infobox-image img", workers: 4

  export :json, path: "output/mongodb/movies.json"
  export :csv, path: "output/mongodb/movies.csv"
  export :yaml, path: "output/mongodb/movies.yaml"
  archive path: "output/mongodb/movies.zip"
end
