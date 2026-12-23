# What is not mine

iFind itself is under the [GPL-3.0](LICENSE). These parts come from other people. Each license allows them inside a GPL program ([the list of the FSF](https://www.gnu.org/licenses/license-list.html)).

| Part | Where | By | License |
| --- | --- | --- | --- |
| The model that knows what a text means | A release of this repository. `mac/build.sh` puts it into the app | [all-mpnet-base-v2](https://huggingface.co/sentence-transformers/all-mpnet-base-v2) by sentence-transformers. **Changed:** I trained it further with `mac/model/train.py`, and made it smaller (6 bit) | [Apache 2.0](licenses/Apache-2.0.txt), also my version |
| Its list of words | `mac/model/words.txt` | The same model. The list was first made for [BERT](https://github.com/google-research/bert), by Google | [Apache 2.0](licenses/Apache-2.0.txt) |
| The sign on the button "Continue with ChatGPT" | `web/mac/ask.css` | The drawing is from [Simple Icons](https://simpleicons.org). The sign belongs to OpenAI, which [wants it on this button](https://developers.openai.com/siwc/quickstart) | CC0 for the drawing. It gives no right to the sign |
| Seven test photos | `fixtures/photos`, and the picture and the film in the README | See [CREDITS.md](fixtures/photos/CREDITS.md) | CC0 or public domain |
| 4,500 text messages for the search tests | Not in here. `fixtures/make_fixture.py --plain` downloads them, to try the search by hand | [SMS Spam Collection](https://archive.ics.uci.edu/dataset/228/sms+spam+collection) by Tiago Almeida and José María Gómez Hidalgo | CC BY 4.0 |
| What brings a new version | `mac/build.sh` loads it and checks its checksum. It lies in `Contents/Frameworks`, and iFind itself never loads it | [Sparkle](https://github.com/sparkle-project/Sparkle) by Andy Matuschak and the Sparkle Project | MIT and others, see `Sparkle-LICENSE.txt` in the app |

The app has no other library, no font and no picture of anybody else. The signs for links, photos, documents and places are drawn by macOS while iFind runs, so they are not in here.

AI models wrote the texts that the model was trained on (`mac/model/pairs.txt`), the word lists of the search (`web/src/lexicon.js`) and the test chats. No real message is in this repository. Only the SMS Spam Collection has real ones, which somebody else published for this.
