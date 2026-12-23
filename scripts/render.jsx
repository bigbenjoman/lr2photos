// Renders edited photos at full size through Adobe Camera Raw, which reads the same XMP / .acr settings
// Lightroom exports. Called by render.sh with LR_JOB = {files, out, log}. Never saves over a source file.
(function () {
  app.displayDialogs = DialogModes.NO;
  var log = new File(LR_JOB.log); log.encoding = "UTF-8";
  function say(s) { log.open("a"); log.writeln(s); log.close(); }
  for (var i = 0; i < LR_JOB.files.length; i++) {
    var src = new File(LR_JOB.files[i]), t = new Date(), d = null;
    try {
      d = app.open(src);
      if (d.colorProfileType == ColorProfile.NONE) d.colorProfileName = "sRGB IEC61966-2.1"; // untagged means sRGB
      var info = d.width.as("px") + "x" + d.height.as("px") + " " + d.colorProfileName;
      if (d.colorProfileName != "Display P3") d.convertProfile("Display P3", Intent.RELATIVECOLORIMETRIC, true, true);
      if (d.layers.length > 1) d.flatten();
      d.bitsPerChannel = BitsPerChannelType.EIGHT;
      var j = new JPEGSaveOptions(); j.quality = 12; j.embedColorProfile = true;
      d.saveAs(new File(LR_JOB.out + "/" + decodeURI(src.name) + ".jpg"), j, true, Extension.LOWERCASE);
      say("OK\t" + decodeURI(src.name) + "\t" + info + "\t" + (new Date() - t) + "ms");
    } catch (e) { say("ERR\t" + decodeURI(src.name) + "\t" + e); }
    if (d) d.close(SaveOptions.DONOTSAVECHANGES);
  }
  say("DONE");
})();
