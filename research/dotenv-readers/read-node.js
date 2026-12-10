// A probe for decision 0005, not part of keystow: reads each dotenv file of a directory with the dotenv package, with
// two versions of dotenv-expand on top of it, as Next.js and Vite use one, and with Node's own reader, and prints what
// each read as JSON.
const fs = require("node:fs")
const path = require("node:path")
const util = require("node:util")
const dotenv = require("dotenv")
const { expand } = require("dotenv-expand")
const { expand: expand12 } = require("dotenv-expand-12")

const directory = process.argv[2]
const results = {}
for (const file of fs
  .readdirSync(directory)
  .filter((name) => name.endsWith(".env"))
  .sort()) {
  const text = fs.readFileSync(path.join(directory, file), "utf8")
  const read = {}
  const attempt = (reader, parse) => {
    try {
      read[reader] = parse()
    } catch (error) {
      read[reader] = { "(error)": String(error.message).slice(0, 80) }
    }
  }
  attempt("dotenv", () => dotenv.parse(text))
  attempt("dotenv-expand", () => expand({ parsed: { ...dotenv.parse(text) }, processEnv: {} }).parsed)
  attempt("dotenv-expand-12", () => expand12({ parsed: { ...dotenv.parse(text) }, processEnv: {} }).parsed)
  attempt("node", () => util.parseEnv(text))
  results[file.replace(/\.env$/, "")] = read
}
process.stdout.write(JSON.stringify(results))
