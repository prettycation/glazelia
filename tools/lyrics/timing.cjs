'use strict'

// Run the same segmentation, features and inference code as the QML widget.
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')
const file = path.join(__dirname, '../../widgets/Shared/LyricsTiming.js')
const source = fs.readFileSync(file, 'utf8').replace(/^\.pragma library\r?\n/, '')
const timing = {}
vm.runInNewContext(source, timing, { filename: file })
module.exports = timing
