/* /brand — local interactive geometry, reduced-motion preview, and SVG/PNG
 * export for the solar instrument, the field, and the backdrop composer.
 *
 * Everything renders and exports locally in the browser with zero network
 * requests. Progressive enhancement only: without JavaScript, the page falls
 * back to static inline figures and plain download links.
 */
(function (root, factory) {
  var api = factory();
  if (typeof module !== 'undefined' && module.exports) {
    module.exports = api;
  }
  if (root) {
    root.SOLSTONE_BRAND_STUDIO = api;
    if (typeof document !== 'undefined') {
      if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', function () { api.mount(document); });
      } else {
        api.mount(document);
      }
    }
  }
})(typeof window !== 'undefined' ? window : globalThis, function () {
  'use strict';

  var PHI = (1 + Math.sqrt(5)) / 2;
  var RAD = Math.PI / 180;

  var COLORS = {
    gold: '#FFCC33',
    orange: '#E8913A',
    tile: '#FCF3E4',
    surface: '#FEFCF8',
    ink: '#1A1A1A',
    white: '#FFFFFF'
  };

  var RING_R = 6.5;
  var RING_SW = 2 / PHI + 0.5; // 1.736067977

  var MARK_BEAMS_D =
    'M16 2.5 Q17.057687783 5.007810543 18.589661566 7.257449068 A9.118033989 9.118033989 0 0 0 13.410338434 7.257449068 Q14.942312217 5.007810543 16 2.5 Z ' +
    'M23.935100906 5.078270576 Q23.316734245 7.728825204 23.233822722 10.449292599 A9.118033989 9.118033989 0 0 0 19.043662288 7.404962845 Q21.605359462 6.485438643 23.935100906 5.078270576 Z ' +
    'M28.83926297 11.828270576 Q26.781036911 13.609147511 25.114909466 15.761317696 A9.118033989 9.118033989 0 0 0 23.514410599 10.83548868 Q26.127349912 11.597305794 28.83926297 11.828270576 Z ' +
    'M28.83926297 20.171729424 Q26.127349912 20.402694206 23.514410599 21.16451132 A9.118033989 9.118033989 0 0 0 25.114909466 16.238682304 Q26.781036911 18.390852489 28.83926297 20.171729424 Z ' +
    'M23.935100906 26.921729424 Q21.605359462 25.514561357 19.043662288 24.595037155 A9.118033989 9.118033989 0 0 0 23.233822722 21.550707401 Q23.316734245 24.271174796 23.935100906 26.921729424 Z ' +
    'M16 29.5 Q14.942312217 26.992189457 13.410338434 24.742550932 A9.118033989 9.118033989 0 0 0 18.589661566 24.742550932 Q17.057687783 26.992189457 16 29.5 Z ' +
    'M8.064899094 26.921729424 Q8.683265755 24.271174796 8.766177278 21.550707401 A9.118033989 9.118033989 0 0 0 12.956337712 24.595037155 Q10.394640538 25.514561357 8.064899094 26.921729424 Z ' +
    'M3.16073703 20.171729424 Q5.218963089 18.390852489 6.885090534 16.238682304 A9.118033989 9.118033989 0 0 0 8.485589401 21.16451132 Q5.872650088 20.402694206 3.16073703 20.171729424 Z ' +
    'M3.16073703 11.828270576 Q5.872650088 11.597305794 8.485589401 10.83548868 A9.118033989 9.118033989 0 0 0 6.885090534 15.761317696 Q5.218963089 13.609147511 3.16073703 11.828270576 Z ' +
    'M8.064899094 5.078270576 Q10.394640538 6.485438643 12.956337712 7.404962845 A9.118033989 9.118033989 0 0 0 8.766177278 10.449292599 Q8.683265755 7.728825204 8.064899094 5.078270576 Z';

  // Outlined Comfortaa Bold glyph paths matching the published lockup SVGs.
  var STACKED_LETTERS = [
    'M4.370 34.254Q4.062 34.254 3.801 34.159Q3.539 34.065 3.394 33.920Q3.328 33.849 3.339 33.759Q3.350 33.669 3.424 33.612Q3.512 33.541 3.598 33.552Q3.684 33.563 3.746 33.629Q3.820 33.713 3.985 33.785Q4.150 33.858 4.353 33.858Q4.608 33.858 4.742 33.774Q4.876 33.691 4.881 33.559Q4.885 33.427 4.755 33.330Q4.626 33.233 4.282 33.172Q3.838 33.084 3.638 32.908Q3.438 32.732 3.438 32.476Q3.438 32.252 3.570 32.105Q3.702 31.957 3.908 31.885Q4.115 31.812 4.340 31.812Q4.630 31.812 4.854 31.904Q5.079 31.997 5.211 32.160Q5.272 32.230 5.268 32.307Q5.264 32.384 5.193 32.437Q5.123 32.485 5.026 32.468Q4.929 32.450 4.863 32.388Q4.753 32.283 4.626 32.243Q4.498 32.204 4.331 32.204Q4.137 32.204 4.003 32.270Q3.869 32.336 3.869 32.463Q3.869 32.542 3.911 32.606Q3.952 32.670 4.076 32.721Q4.199 32.771 4.436 32.820Q4.766 32.886 4.958 32.987Q5.149 33.088 5.233 33.222Q5.316 33.356 5.316 33.532Q5.316 33.735 5.209 33.898Q5.101 34.060 4.892 34.157Q4.683 34.254 4.370 34.254Z',
    'M6.676 34.254Q6.320 34.254 6.047 34.098Q5.774 33.942 5.618 33.667Q5.462 33.392 5.462 33.035Q5.462 32.674 5.618 32.399Q5.774 32.124 6.047 31.968Q6.320 31.812 6.676 31.812Q7.028 31.812 7.301 31.968Q7.574 32.124 7.730 32.399Q7.886 32.674 7.886 33.035Q7.886 33.392 7.732 33.667Q7.578 33.942 7.305 34.098Q7.032 34.254 6.676 34.254ZM6.676 33.858Q6.905 33.858 7.081 33.752Q7.257 33.647 7.356 33.462Q7.455 33.277 7.455 33.035Q7.455 32.793 7.356 32.606Q7.257 32.419 7.081 32.314Q6.905 32.208 6.676 32.208Q6.447 32.208 6.271 32.314Q6.095 32.419 5.994 32.606Q5.893 32.793 5.893 33.035Q5.893 33.277 5.994 33.462Q6.095 33.647 6.271 33.752Q6.447 33.858 6.676 33.858Z',
    'M8.691 34.236Q8.498 34.236 8.348 34.131Q8.198 34.025 8.115 33.843Q8.031 33.660 8.031 33.422V31.020Q8.031 30.923 8.093 30.862Q8.154 30.800 8.251 30.800Q8.348 30.800 8.410 30.862Q8.471 30.923 8.471 31.020V33.422Q8.471 33.585 8.533 33.691Q8.594 33.796 8.691 33.796H8.801Q8.889 33.796 8.944 33.858Q8.999 33.920 8.999 34.016Q8.999 34.113 8.916 34.175Q8.832 34.236 8.700 34.236Z',
    'M10.187 34.254Q9.879 34.254 9.617 34.159Q9.356 34.065 9.210 33.920Q9.144 33.849 9.155 33.759Q9.166 33.669 9.241 33.612Q9.329 33.541 9.415 33.552Q9.501 33.563 9.562 33.629Q9.637 33.713 9.802 33.785Q9.967 33.858 10.170 33.858Q10.425 33.858 10.559 33.774Q10.693 33.691 10.698 33.559Q10.702 33.427 10.572 33.330Q10.442 33.233 10.099 33.172Q9.655 33.084 9.455 32.908Q9.254 32.732 9.254 32.476Q9.254 32.252 9.386 32.105Q9.518 31.957 9.725 31.885Q9.932 31.812 10.156 31.812Q10.447 31.812 10.671 31.904Q10.896 31.997 11.028 32.160Q11.089 32.230 11.085 32.307Q11.080 32.384 11.010 32.437Q10.940 32.485 10.843 32.468Q10.746 32.450 10.680 32.388Q10.570 32.283 10.442 32.243Q10.315 32.204 10.148 32.204Q9.954 32.204 9.820 32.270Q9.686 32.336 9.686 32.463Q9.686 32.542 9.727 32.606Q9.769 32.670 9.892 32.721Q10.016 32.771 10.253 32.820Q10.583 32.886 10.775 32.987Q10.966 33.088 11.050 33.222Q11.133 33.356 11.133 33.532Q11.133 33.735 11.025 33.898Q10.918 34.060 10.709 34.157Q10.500 34.254 10.187 34.254Z',
    'M12.462 34.236Q12.242 34.236 12.066 34.124Q11.890 34.012 11.789 33.818Q11.688 33.625 11.688 33.383V31.284Q11.688 31.187 11.749 31.126Q11.811 31.064 11.908 31.064Q12.004 31.064 12.066 31.126Q12.128 31.187 12.128 31.284V33.383Q12.128 33.559 12.224 33.678Q12.321 33.796 12.462 33.796H12.612Q12.691 33.796 12.746 33.858Q12.801 33.920 12.801 34.016Q12.801 34.113 12.728 34.175Q12.656 34.236 12.541 34.236ZM11.485 32.296Q11.393 32.296 11.336 32.243Q11.278 32.190 11.278 32.111Q11.278 32.023 11.336 31.970Q11.393 31.918 11.485 31.918H12.502Q12.594 31.918 12.651 31.970Q12.708 32.023 12.708 32.111Q12.708 32.190 12.651 32.243Q12.594 32.296 12.502 32.296Z',
    'M14.160 34.254Q13.804 34.254 13.531 34.098Q13.258 33.942 13.102 33.667Q12.946 33.392 12.946 33.035Q12.946 32.674 13.102 32.399Q13.258 32.124 13.531 31.968Q13.804 31.812 14.160 31.812Q14.512 31.812 14.785 31.968Q15.058 32.124 15.214 32.399Q15.370 32.674 15.370 33.035Q15.370 33.392 15.216 33.667Q15.062 33.942 14.790 34.098Q14.517 34.254 14.160 34.254ZM14.160 33.858Q14.389 33.858 14.565 33.752Q14.741 33.647 14.840 33.462Q14.939 33.277 14.939 33.035Q14.939 32.793 14.840 32.606Q14.741 32.419 14.565 32.314Q14.389 32.208 14.160 32.208Q13.932 32.208 13.756 32.314Q13.580 32.419 13.478 32.606Q13.377 32.793 13.377 33.035Q13.377 33.277 13.478 33.462Q13.580 33.647 13.756 33.752Q13.932 33.858 14.160 33.858Z',
    'M17.548 34.241Q17.452 34.241 17.388 34.177Q17.324 34.113 17.324 34.016V32.934Q17.324 32.683 17.232 32.525Q17.139 32.366 16.983 32.289Q16.827 32.212 16.624 32.212Q16.440 32.212 16.290 32.287Q16.140 32.362 16.052 32.487Q15.964 32.613 15.964 32.776H15.687Q15.687 32.498 15.821 32.281Q15.956 32.063 16.189 31.935Q16.422 31.808 16.712 31.808Q17.016 31.808 17.256 31.937Q17.496 32.067 17.634 32.318Q17.773 32.569 17.773 32.934V34.016Q17.773 34.113 17.709 34.177Q17.645 34.241 17.548 34.241ZM15.740 34.241Q15.643 34.241 15.579 34.177Q15.516 34.113 15.516 34.016V32.054Q15.516 31.953 15.579 31.891Q15.643 31.830 15.740 31.830Q15.841 31.830 15.903 31.891Q15.964 31.953 15.964 32.054V34.016Q15.964 34.113 15.903 34.177Q15.841 34.241 15.740 34.241Z',
    'M19.172 34.254Q18.807 34.254 18.523 34.098Q18.239 33.942 18.079 33.667Q17.918 33.392 17.918 33.035Q17.918 32.674 18.070 32.399Q18.222 32.124 18.490 31.968Q18.758 31.812 19.106 31.812Q19.449 31.812 19.696 31.964Q19.942 32.116 20.072 32.382Q20.202 32.648 20.202 32.996Q20.202 33.079 20.144 33.134Q20.087 33.189 19.999 33.189H18.226V32.837H19.986L19.806 32.960Q19.801 32.740 19.718 32.567Q19.634 32.393 19.480 32.292Q19.326 32.190 19.106 32.190Q18.855 32.190 18.677 32.300Q18.499 32.410 18.406 32.602Q18.314 32.793 18.314 33.035Q18.314 33.277 18.424 33.466Q18.534 33.656 18.728 33.766Q18.921 33.876 19.172 33.876Q19.308 33.876 19.451 33.825Q19.594 33.774 19.682 33.708Q19.748 33.660 19.825 33.658Q19.902 33.656 19.960 33.704Q20.034 33.770 20.039 33.849Q20.043 33.928 19.968 33.986Q19.819 34.104 19.597 34.179Q19.374 34.254 19.172 34.254Z',
    'M20.650 34.307Q20.527 34.307 20.437 34.217Q20.347 34.126 20.347 34.003Q20.347 33.876 20.437 33.785Q20.527 33.695 20.650 33.695Q20.778 33.695 20.866 33.785Q20.954 33.876 20.954 34.003Q20.954 34.126 20.866 34.217Q20.778 34.307 20.650 34.307Z',
    'M22.226 34.254Q21.904 34.254 21.649 34.093Q21.394 33.933 21.247 33.658Q21.099 33.383 21.099 33.035Q21.099 32.688 21.260 32.410Q21.420 32.133 21.695 31.973Q21.970 31.812 22.314 31.812Q22.657 31.812 22.930 31.973Q23.202 32.133 23.363 32.410Q23.524 32.688 23.524 33.035H23.352Q23.352 33.383 23.205 33.658Q23.057 33.933 22.802 34.093Q22.547 34.254 22.226 34.254ZM22.314 33.858Q22.538 33.858 22.714 33.750Q22.890 33.642 22.991 33.455Q23.092 33.268 23.092 33.035Q23.092 32.798 22.991 32.611Q22.890 32.424 22.714 32.316Q22.538 32.208 22.314 32.208Q22.094 32.208 21.915 32.316Q21.737 32.424 21.634 32.611Q21.530 32.798 21.530 33.035Q21.530 33.268 21.634 33.455Q21.737 33.642 21.915 33.750Q22.094 33.858 22.314 33.858ZM23.299 34.241Q23.202 34.241 23.139 34.177Q23.075 34.113 23.075 34.016V33.343L23.158 32.877L23.524 33.035V34.016Q23.524 34.113 23.460 34.177Q23.396 34.241 23.299 34.241Z',
    'M23.893 35.266Q23.796 35.266 23.733 35.202Q23.669 35.138 23.669 35.042V33.035Q23.673 32.688 23.832 32.410Q23.990 32.133 24.263 31.973Q24.536 31.812 24.879 31.812Q25.226 31.812 25.499 31.973Q25.772 32.133 25.933 32.410Q26.093 32.688 26.093 33.035Q26.093 33.383 25.946 33.658Q25.798 33.933 25.543 34.093Q25.288 34.254 24.967 34.254Q24.707 34.254 24.489 34.146Q24.272 34.038 24.118 33.854V35.042Q24.118 35.138 24.056 35.202Q23.994 35.266 23.893 35.266ZM24.879 33.858Q25.103 33.858 25.279 33.750Q25.455 33.642 25.559 33.455Q25.662 33.268 25.662 33.035Q25.662 32.798 25.559 32.611Q25.455 32.424 25.279 32.316Q25.103 32.208 24.879 32.208Q24.659 32.208 24.481 32.316Q24.302 32.424 24.201 32.611Q24.100 32.798 24.100 33.035Q24.100 33.268 24.201 33.455Q24.302 33.642 24.481 33.750Q24.659 33.858 24.879 33.858Z',
    'M26.463 35.266Q26.366 35.266 26.302 35.202Q26.238 35.138 26.238 35.042V33.035Q26.243 32.688 26.401 32.410Q26.560 32.133 26.832 31.973Q27.105 31.812 27.448 31.812Q27.796 31.812 28.069 31.973Q28.342 32.133 28.502 32.410Q28.663 32.688 28.663 33.035Q28.663 33.383 28.515 33.658Q28.368 33.933 28.113 34.093Q27.858 34.254 27.536 34.254Q27.277 34.254 27.059 34.146Q26.841 34.038 26.687 33.854V35.042Q26.687 35.138 26.626 35.202Q26.564 35.266 26.463 35.266ZM27.448 33.858Q27.673 33.858 27.849 33.750Q28.025 33.642 28.128 33.455Q28.232 33.268 28.232 33.035Q28.232 32.798 28.128 32.611Q28.025 32.424 27.849 32.316Q27.673 32.208 27.448 32.208Q27.228 32.208 27.050 32.316Q26.872 32.424 26.771 32.611Q26.670 32.798 26.670 33.035Q26.670 33.268 26.771 33.455Q26.872 33.642 27.050 33.750Q27.228 33.858 27.448 33.858Z'
  ];

  var HORIZ_LETTERS = [
    'M40.044 22.708Q38.364 22.708 36.936 22.192Q35.508 21.676 34.716 20.884Q34.356 20.500 34.416 20.008Q34.476 19.516 34.884 19.204Q35.364 18.820 35.832 18.880Q36.300 18.940 36.636 19.300Q37.044 19.756 37.944 20.152Q38.844 20.548 39.948 20.548Q41.340 20.548 42.072 20.092Q42.804 19.636 42.828 18.916Q42.852 18.196 42.144 17.668Q41.436 17.140 39.564 16.804Q37.140 16.324 36.048 15.364Q34.956 14.404 34.956 13.012Q34.956 11.788 35.676 10.984Q36.396 10.180 37.524 9.784Q38.652 9.388 39.876 9.388Q41.460 9.388 42.684 9.892Q43.908 10.396 44.628 11.284Q44.964 11.668 44.940 12.088Q44.916 12.508 44.532 12.796Q44.148 13.060 43.620 12.964Q43.092 12.868 42.732 12.532Q42.132 11.956 41.436 11.740Q40.740 11.524 39.828 11.524Q38.772 11.524 38.040 11.884Q37.308 12.244 37.308 12.940Q37.308 13.372 37.536 13.720Q37.764 14.068 38.436 14.344Q39.108 14.620 40.404 14.884Q42.204 15.244 43.248 15.796Q44.292 16.348 44.748 17.080Q45.204 17.812 45.204 18.772Q45.204 19.876 44.616 20.764Q44.028 21.652 42.888 22.180Q41.748 22.708 40.044 22.708Z',
    'M52.620 22.708Q50.676 22.708 49.188 21.856Q47.700 21.004 46.848 19.504Q45.996 18.004 45.996 16.060Q45.996 14.092 46.848 12.592Q47.700 11.092 49.188 10.240Q50.676 9.388 52.620 9.388Q54.540 9.388 56.028 10.240Q57.516 11.092 58.368 12.592Q59.220 14.092 59.220 16.060Q59.220 18.004 58.380 19.504Q57.540 21.004 56.052 21.856Q54.564 22.708 52.620 22.708ZM52.620 20.548Q53.868 20.548 54.828 19.972Q55.788 19.396 56.328 18.388Q56.868 17.380 56.868 16.060Q56.868 14.740 56.328 13.720Q55.788 12.700 54.828 12.124Q53.868 11.548 52.620 11.548Q51.372 11.548 50.412 12.124Q49.452 12.700 48.900 13.720Q48.348 14.740 48.348 16.060Q48.348 17.380 48.900 18.388Q49.452 19.396 50.412 19.972Q51.372 20.548 52.620 20.548Z',
    'M63.612 22.612Q62.556 22.612 61.740 22.036Q60.924 21.460 60.468 20.464Q60.012 19.468 60.012 18.172V5.068Q60.012 4.540 60.348 4.204Q60.684 3.868 61.212 3.868Q61.740 3.868 62.076 4.204Q62.412 4.540 62.412 5.068V18.172Q62.412 19.060 62.748 19.636Q63.084 20.212 63.612 20.212H64.212Q64.692 20.212 64.992 20.548Q65.292 20.884 65.292 21.412Q65.292 21.940 64.836 22.276Q64.380 22.612 63.660 22.612Z',
    'M71.772 22.708Q70.092 22.708 68.664 22.192Q67.236 21.676 66.444 20.884Q66.084 20.500 66.144 20.008Q66.204 19.516 66.612 19.204Q67.092 18.820 67.560 18.880Q68.028 18.940 68.364 19.300Q68.772 19.756 69.672 20.152Q70.572 20.548 71.676 20.548Q73.068 20.548 73.800 20.092Q74.532 19.636 74.556 18.916Q74.580 18.196 73.872 17.668Q73.164 17.140 71.292 16.804Q68.868 16.324 67.776 15.364Q66.684 14.404 66.684 13.012Q66.684 11.788 67.404 10.984Q68.124 10.180 69.252 9.784Q70.380 9.388 71.604 9.388Q73.188 9.388 74.412 9.892Q75.636 10.396 76.356 11.284Q76.692 11.668 76.668 12.088Q76.644 12.508 76.260 12.796Q75.876 13.060 75.348 12.964Q74.820 12.868 74.460 12.532Q73.860 11.956 73.164 11.740Q72.468 11.524 71.556 11.524Q70.500 11.524 69.768 11.884Q69.036 12.244 69.036 12.940Q69.036 13.372 69.264 13.720Q69.492 14.068 70.164 14.344Q70.836 14.620 72.132 14.884Q73.932 15.244 74.976 15.796Q76.020 16.348 76.476 17.080Q76.932 17.812 76.932 18.772Q76.932 19.876 76.344 20.764Q75.756 21.652 74.616 22.180Q73.476 22.708 71.772 22.708Z',
    'M84.180 22.612Q82.980 22.612 82.020 22.000Q81.060 21.388 80.508 20.332Q79.956 19.276 79.956 17.956V6.508Q79.956 5.980 80.292 5.644Q80.628 5.308 81.156 5.308Q81.684 5.308 82.020 5.644Q82.356 5.980 82.356 6.508V17.956Q82.356 18.916 82.884 19.564Q83.412 20.212 84.180 20.212H84.996Q85.428 20.212 85.728 20.548Q86.028 20.884 86.028 21.412Q86.028 21.940 85.632 22.276Q85.236 22.612 84.612 22.612ZM78.852 12.028Q78.348 12.028 78.036 11.740Q77.724 11.452 77.724 11.020Q77.724 10.540 78.036 10.252Q78.348 9.964 78.852 9.964H84.396Q84.900 9.964 85.212 10.252Q85.524 10.540 85.524 11.020Q85.524 11.452 85.212 11.740Q84.900 12.028 84.396 12.028Z',
    'M93.444 22.708Q91.500 22.708 90.012 21.856Q88.524 21.004 87.672 19.504Q86.820 18.004 86.820 16.060Q86.820 14.092 87.672 12.592Q88.524 11.092 90.012 10.240Q91.500 9.388 93.444 9.388Q95.364 9.388 96.852 10.240Q98.340 11.092 99.192 12.592Q100.044 14.092 100.044 16.060Q100.044 18.004 99.204 19.504Q98.364 21.004 96.876 21.856Q95.388 22.708 93.444 22.708ZM93.444 20.548Q94.692 20.548 95.652 19.972Q96.612 19.396 97.152 18.388Q97.692 17.380 97.692 16.060Q97.692 14.740 97.152 13.720Q96.612 12.700 95.652 12.124Q94.692 11.548 93.444 11.548Q92.196 11.548 91.236 12.124Q90.276 12.700 89.724 13.720Q89.172 14.740 89.172 16.060Q89.172 17.380 89.724 18.388Q90.276 19.396 91.236 19.972Q92.196 20.548 93.444 20.548Z',
    'M111.924 22.636Q111.396 22.636 111.048 22.288Q110.700 21.940 110.700 21.412V15.508Q110.700 14.140 110.196 13.276Q109.692 12.412 108.840 11.992Q107.988 11.572 106.884 11.572Q105.876 11.572 105.060 11.980Q104.244 12.388 103.764 13.072Q103.284 13.756 103.284 14.644H101.772Q101.772 13.132 102.504 11.944Q103.236 10.756 104.508 10.060Q105.780 9.364 107.364 9.364Q109.020 9.364 110.328 10.072Q111.636 10.780 112.392 12.148Q113.148 13.516 113.148 15.508V21.412Q113.148 21.940 112.800 22.288Q112.452 22.636 111.924 22.636ZM102.060 22.636Q101.532 22.636 101.184 22.288Q100.836 21.940 100.836 21.412V10.708Q100.836 10.156 101.184 9.820Q101.532 9.484 102.060 9.484Q102.612 9.484 102.948 9.820Q103.284 10.156 103.284 10.708V21.412Q103.284 21.940 102.948 22.288Q102.612 22.636 102.060 22.636Z',
    'M120.780 22.708Q118.788 22.708 117.240 21.856Q115.692 21.004 114.816 19.504Q113.940 18.004 113.940 16.060Q113.940 14.092 114.768 12.592Q115.596 11.092 117.060 10.240Q118.524 9.388 120.420 9.388Q122.292 9.388 123.636 10.216Q124.980 11.044 125.688 12.496Q126.396 13.948 126.396 15.844Q126.396 16.300 126.084 16.600Q125.772 16.900 125.292 16.900H115.620V14.980H125.220L124.236 15.652Q124.212 14.452 123.756 13.504Q123.300 12.556 122.460 12.004Q121.620 11.452 120.420 11.452Q119.052 11.452 118.080 12.052Q117.108 12.652 116.604 13.696Q116.100 14.740 116.100 16.060Q116.100 17.380 116.700 18.412Q117.300 19.444 118.356 20.044Q119.412 20.644 120.780 20.644Q121.524 20.644 122.304 20.368Q123.084 20.092 123.564 19.732Q123.924 19.468 124.344 19.456Q124.764 19.444 125.076 19.708Q125.484 20.068 125.508 20.500Q125.532 20.932 125.124 21.244Q124.308 21.892 123.096 22.300Q121.884 22.708 120.780 22.708Z'
  ];

  var DOSES = {
    construction: { rate: 0, edge: 0.55 },
    sparse: { rate: 0.10, edge: 0.32 },
    half: { rate: 0.32, edge: 0.26 },
    full: { rate: 0.62, edge: 0.18 }
  };
  var SECOND_RATE = 0.34;

  var STUDIO_SIZES = {
    social: { w: 1200, h: 630 },
    slide: { w: 1920, h: 1080 },
    square: { w: 1080, h: 1080 }
  };

  var STUDIO_GROUNDS = {
    tile: COLORS.tile,
    surface: COLORS.surface,
    ink: COLORS.ink
  };

  function n2(v) { return Math.round(v * 100) / 100; }
  function n3(v) { return Number(v.toFixed(3)); }
  function escAttr(s) {
    return String(s || '').replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
  }

  function markInner(gold, orange) {
    return '<path fill="' + (gold || COLORS.gold) + '" d="' + MARK_BEAMS_D + '"/>' +
      '<circle cx="16" cy="16" r="6.5" fill="none" stroke="' + (orange || COLORS.orange) + '" stroke-width="1.736067977"/>';
  }

  function placeMark(cx, cy, size, gold, orange) {
    return '<g transform="translate(' + n3(cx) + ' ' + n3(cy) + ') scale(' + (size / 27).toFixed(6) + ') translate(-16 -16)">' +
      markInner(gold, orange) + '</g>';
  }

  function lockupSvg(kind, x, y, width, height, onInk) {
    var beamCol = onInk ? COLORS.white : COLORS.gold;
    var accentCol = onInk ? COLORS.white : COLORS.orange;
    if (kind === 'stacked') {
      var lettersS = STACKED_LETTERS.map(function (d) {
        return '<path fill="' + accentCol + '" fill-rule="nonzero" d="' + d + '"/>';
      }).join('');
      return '<svg x="' + n2(x) + '" y="' + n2(y) + '" width="' + n2(width) + '" height="' + n2(height) + '" viewBox="2.5 2.5 27 32.766">' +
        markInner(beamCol, accentCol) + lettersS + '</svg>';
    }
    if (kind === 'horizontal') {
      var lettersH = HORIZ_LETTERS.map(function (d) {
        return '<path fill="' + accentCol + '" fill-rule="nonzero" d="' + d + '"/>';
      }).join('');
      return '<svg x="' + n2(x) + '" y="' + n2(y) + '" width="' + n2(width) + '" height="' + n2(height) + '" viewBox="0.592884436 -0.2 125.803 32.4">' +
        '<g transform="translate(16 16) scale(1.2) translate(-16 -16)">' + markInner(beamCol, accentCol) + '</g>' +
        lettersH + '</svg>';
    }
    return '';
  }

  // ---- Solar Instrument (real solar geometry, stereographic projection) ----
  var _solarCache = null;

  function seq(a, b, count) {
    var out = [];
    for (var i = 0; i < count; i++) out.push(a + (b - a) * i / (count - 1));
    return out;
  }

  function dateNumber(dateStr) {
    return Math.floor((Date.parse(dateStr + 'T12:00:00Z') - Date.UTC(2026, 0, 1)) / 86400000) + 1;
  }

  function declination(dateStr) {
    var g = 2 * Math.PI / 365 * (dateNumber(dateStr) - 1);
    return 0.006918 - 0.399912 * Math.cos(g) + 0.070257 * Math.sin(g) -
      0.006758 * Math.cos(2 * g) + 0.000907 * Math.sin(2 * g) -
      0.002697 * Math.cos(3 * g) + 0.00148 * Math.sin(3 * g);
  }

  function buildSolarInstrument() {
    if (_solarCache) return _solarCache;
    var lat = 39.74 * RAD;
    var centre = [152.4, 186];
    var scale = 130;
    var size = 104;
    var clearMm = 3;
    var strokeMm = 1.1;
    var dotMm = 4.4;
    var centreDotMm = 6;
    var dates = ['2026-06-21', '2026-08-01', '2026-09-01', '2026-09-22', '2026-11-01', '2026-12-21'];
    var hours = [6, 8, 10, 12, 14, 16, 18];
    var dotHours = [8, 10, 12, 14, 16];
    var altitudes = [0, 20, 40, 60];

    function vector(dec, h) {
      var ha = (h - 12) * 15 * RAD;
      return {
        east: -Math.cos(dec) * Math.sin(ha),
        north: Math.cos(lat) * Math.sin(dec) - Math.sin(lat) * Math.cos(dec) * Math.cos(ha),
        up: Math.sin(lat) * Math.sin(dec) + Math.cos(lat) * Math.cos(dec) * Math.cos(ha)
      };
    }

    function solar(dateStr, h) { return vector(declination(dateStr), h); }
    function altAz(alt, az) {
      return {
        east: Math.cos(alt * RAD) * Math.sin(az * RAD),
        north: Math.cos(alt * RAD) * Math.cos(az * RAD),
        up: Math.sin(alt * RAD)
      };
    }
    function project(v) {
      return [centre[0] + scale * v.east / (1 + v.up), centre[1] - scale * v.north / (1 + v.up)];
    }

    var mark = project({ east: 0, north: 0, up: 1 });
    var blank = size / 2 + clearMm;
    var paths = [];
    var dots = [];

    function add(pts) { if (pts.length > 1) paths.push(pts); }
    function trace(vs) {
      var ps = [];
      for (var i = 0; i < vs.length; i++) {
        if (vs[i].up >= -1e-10) ps.push(project(vs[i]));
        else { add(ps); ps = []; }
      }
      add(ps);
    }
    function addDot(p, d) {
      d = d || dotMm;
      if (Math.hypot(p[0] - mark[0], p[1] - mark[1]) > blank + d / 2) {
        dots.push({ x: p[0], y: p[1], r: d / 2 });
      }
    }

    altitudes.forEach(function (alt) {
      add(seq(24, 336, 313).map(function (a) { return project(altAz(alt, a)); }));
    });
    seq(30, 330, 31).forEach(function (az) {
      var len = az % 30 === 0 ? 8 : 4;
      var a = az * RAD;
      add([
        [centre[0] + scale * Math.sin(a), centre[1] - scale * Math.cos(a)],
        [centre[0] + (scale + len) * Math.sin(a), centre[1] - (scale + len) * Math.cos(a)]
      ]);
    });
    dates.forEach(function (dateStr, idx) {
      var dec = declination(dateStr);
      var ha = Math.acos(-Math.tan(lat) * Math.tan(dec)) / RAD / 15;
      trace(seq(12 - ha, 12 + ha, 401).map(function (h) { return solar(dateStr, h); }));
      if (idx % 2 === 0 || idx === dates.length - 1) {
        dotHours.forEach(function (h) {
          var v = solar(dateStr, h);
          if (v.up > 0) addDot(project(v), dotMm);
        });
      }
    });
    var d0 = declination('2026-12-21');
    var d1 = declination('2026-06-21');
    hours.forEach(function (h) {
      trace(seq(d0, d1, 181).map(function (d) { return vector(d, h); }));
    });
    [0, 90, 180, 270].forEach(function (az) {
      var a = az * RAD;
      var r1 = az === 0 ? scale + 16 : scale + 12;
      add([
        [centre[0] + 8 * Math.sin(a), centre[1] - 8 * Math.cos(a)],
        [centre[0] + r1 * Math.sin(a), centre[1] - r1 * Math.cos(a)]
      ]);
    });
    addDot(centre, centreDotMm);

    function outsideSegments(ps) {
      var result = [];
      var chain = [];
      function flush() { if (chain.length > 1) result.push(chain); chain = []; }
      for (var i = 1; i < ps.length; i++) {
        var a = ps[i - 1], b = ps[i];
        var dx = b[0] - a[0], dy = b[1] - a[1];
        var ox = a[0] - mark[0], oy = a[1] - mark[1];
        var aa = dx * dx + dy * dy;
        var bb = 2 * (ox * dx + oy * dy);
        var cc = ox * ox + oy * oy - blank * blank;
        var disc = bb * bb - 4 * aa * cc;
        var ts = [0, 1];
        if (disc > 0 && aa > 0) {
          var tA = (-bb - Math.sqrt(disc)) / (2 * aa);
          var tB = (-bb + Math.sqrt(disc)) / (2 * aa);
          if (tA > 0 && tA < 1) ts.push(tA);
          if (tB > 0 && tB < 1) ts.push(tB);
        }
        ts.sort(function (u, v) { return u - v; });
        for (var j = 1; j < ts.length; j++) {
          var t0 = ts[j - 1], t1 = ts[j], mid = (t0 + t1) / 2;
          if (Math.hypot(ox + mid * dx, oy + mid * dy) >= blank - 1e-8) {
            var p = [a[0] + t0 * dx, a[1] + t0 * dy];
            var q = [a[0] + t1 * dx, a[1] + t1 * dy];
            var last = chain[chain.length - 1];
            if (chain.length && Math.hypot(last[0] - p[0], last[1] - p[1]) > 1e-5) flush();
            if (!chain.length) chain.push(p);
            chain.push(q);
          } else {
            flush();
          }
        }
      }
      flush();
      return result;
    }

    var visible = [];
    var minX = Infinity, maxX = -Infinity, minY = Infinity, maxY = -Infinity;
    function expand(x, y, r) {
      if (x - r < minX) minX = x - r;
      if (x + r > maxX) maxX = x + r;
      if (y - r < minY) minY = y - r;
      if (y + r > maxY) maxY = y + r;
    }
    paths.forEach(function (pts) {
      outsideSegments(pts).forEach(function (seg) {
        visible.push(seg);
        for (var k = 0; k < seg.length; k++) expand(seg[k][0], seg[k][1], 1);
      });
    });
    dots.forEach(function (d) { expand(d.x, d.y, d.r); });
    expand(mark[0], mark[1], size / 2);

    var m = 4;
    var side = Math.max(maxX - minX, maxY - minY) + 2 * m;
    var cx = (minX + maxX) / 2;
    var cy = (minY + maxY) / 2;
    var vb = [n3(cx - side / 2), n3(cy - side / 2), n3(side), n3(side)];

    var combinedPathD = visible.map(function (seg) {
      return seg.map(function (pt, idx) {
        return (idx ? 'L' : 'M') + n2(pt[0]) + ',' + n2(pt[1]);
      }).join(' ');
    }).join(' ');

    _solarCache = {
      pathD: combinedPathD,
      dots: dots,
      mark: mark,
      markMm: size,
      strokeMm: strokeMm,
      viewBox: vb
    };
    return _solarCache;
  }

  function solarInnerMarkup(lineColor) {
    var b = buildSolarInstrument();
    var dotsSvg = b.dots.map(function (d) {
      return '<circle cx="' + n2(d.x) + '" cy="' + n2(d.y) + '" r="' + n2(d.r) + '" fill="' + lineColor + '"/>';
    }).join('');
    return '<path d="' + b.pathD + '" fill="none" stroke="' + lineColor + '" stroke-width="' + b.strokeMm + '" stroke-linecap="round" stroke-linejoin="round"/>' +
      dotsSvg + placeMark(b.mark[0], b.mark[1], b.markMm, COLORS.gold, COLORS.orange);
  }

  function renderSolarInstrumentSVG(opts) {
    opts = opts || {};
    var onInk = opts.ground === 'ink';
    var groundHex = onInk ? COLORS.ink : (STUDIO_GROUNDS[opts.ground] || COLORS.tile);
    var lineColor = onInk ? COLORS.tile : COLORS.ink;
    var px = opts.size || 640;
    var b = buildSolarInstrument();
    var vb = b.viewBox;
    var labelAttr = opts.label ? ' role="img" aria-label="' + escAttr(opts.label) + '"' : '';
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="' + vb.join(' ') + '" width="' + px + '" height="' + px + '"' + labelAttr + '>' +
      '<rect x="' + vb[0] + '" y="' + vb[1] + '" width="' + vb[2] + '" height="' + vb[3] + '" fill="' + groundHex + '"/>' +
      solarInnerMarkup(lineColor) + '</svg>';
  }

  // ---- Quasiperiodic Field (Penrose tiling of 36/144 and 72/108 rhombs) ----
  var _unitFieldCache = null;

  function buildUnitField() {
    if (_unitFieldCache) return _unitFieldCache;
    var inv = 1 / PHI;
    var tris = [];
    for (var i = 0; i < 10; i++) {
      var a0 = (i * 36 - 90 - 18) * RAD;
      var a1 = ((i + 1) * 36 - 90 - 18) * RAD;
      var B = [Math.cos(a0), Math.sin(a0)];
      var C = [Math.cos(a1), Math.sin(a1)];
      if (i % 2 === 0) { var tmp = B; B = C; C = tmp; }
      tris.push([0, [0, 0], B, C]);
    }
    function lerp(a, b, t) { return [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t]; }
    for (var step = 0; step < 6; step++) {
      var next = [];
      for (var k = 0; k < tris.length; k++) {
        var t = tris[k], A = t[1], Bp = t[2], Cp = t[3];
        if (t[0] === 0) {
          var P = lerp(A, Bp, inv);
          next.push([0, Cp, P, Bp], [1, P, Cp, A]);
        } else {
          var Q = lerp(Bp, A, inv);
          var R = lerp(Bp, Cp, inv);
          next.push([1, R, Cp, A], [1, Q, R, Bp], [0, R, Q, A]);
        }
      }
      tris = next;
    }

    var seen = Object.create(null);
    var edgeSeen = Object.create(null);
    var fat = [];
    var thin = [];
    var edges = [];

    function rKey(x, y) { return Math.round(x * 1e5) + ',' + Math.round(y * 1e5); }
    for (var m = 0; m < tris.length; m++) {
      var tr = tris[m], pA = tr[1], pB = tr[2], pC = tr[3];
      var pD = [pB[0] + pC[0] - pA[0], pB[1] + pC[1] - pA[1]];
      var poly = [pA, pB, pD, pC];
      var mx = (pA[0] + pD[0]) / 2;
      var my = (pA[1] + pD[1]) / 2;
      var rk = rKey(mx, my);
      if (seen[rk]) continue;
      seen[rk] = 1;
      var hv = Math.sin(mx * 12.9898 + my * 78.233) * 43758.5453;
      var hash = hv - Math.floor(hv);
      var item = { poly: poly, hash: hash };
      if (tr[0] === 0) thin.push(item);
      else fat.push(item);
      for (var e = 0; e < 4; e++) {
        var u = poly[e], v = poly[(e + 1) % 4];
        var ku = rKey(u[0], u[1]), kv = rKey(v[0], v[1]);
        var ek = ku < kv ? ku + '|' + kv : kv + '|' + ku;
        if (!edgeSeen[ek]) {
          edgeSeen[ek] = 1;
          edges.push([u, v]);
        }
      }
    }

    _unitFieldCache = { fat: fat, thin: thin, edges: edges };
    return _unitFieldCache;
  }

  function pointInRect(x, y, r) {
    return x >= r.x0 && x <= r.x1 && y >= r.y0 && y <= r.y1;
  }

  function segIntersectsRect(x0, y0, x1, y1, r) {
    var dx = x1 - x0;
    var dy = y1 - y0;
    var t0 = 0;
    var t1 = 1;
    var checks = [
      [-dx, x0 - r.x0],
      [dx, r.x1 - x0],
      [-dy, y0 - r.y0],
      [dy, r.y1 - y0]
    ];
    for (var i = 0; i < 4; i++) {
      var p = checks[i][0];
      var q = checks[i][1];
      if (p === 0) {
        if (q < 0) return false;
      } else {
        var t = q / p;
        if (p < 0) {
          if (t > t1) return false;
          if (t > t0) t0 = t;
        } else {
          if (t < t0) return false;
          if (t < t1) t1 = t;
        }
      }
    }
    return t0 <= t1;
  }

  function polyIntersectsRect(pts, r) {
    for (var i = 0; i < pts.length; i++) {
      if (pointInRect(pts[i][0], pts[i][1], r)) return true;
    }
    for (var j = 0; j < pts.length; j++) {
      var a = pts[j];
      var b = pts[(j + 1) % pts.length];
      if (segIntersectsRect(a[0], a[1], b[0], b[1], r)) return true;
    }
    var rcx = (r.x0 + r.x1) / 2;
    var rcy = (r.y0 + r.y1) / 2;
    var inside = false;
    for (var k = 0, l = pts.length - 1; k < pts.length; l = k++) {
      var xi = pts[k][0], yi = pts[k][1];
      var xj = pts[l][0], yj = pts[l][1];
      if (((yi > rcy) !== (yj > rcy)) && (rcx < (xj - xi) * (rcy - yi) / (yj - yi) + xi)) {
        inside = !inside;
      }
    }
    return inside;
  }

  function fieldInnerMarkup(W, H, doseKey, onInk, clearZone) {
    var dose = DOSES[doseKey] || DOSES.construction;
    var M = 2 * Math.sqrt(0.08 * W * H / Math.PI);
    var u = M / 27;
    var side = RING_R * u;
    var r = side * Math.pow(PHI, 6);
    var sw = Math.max(1, RING_SW * u / 10);
    var cx = W * 0.5;
    var cy = H * 0.5;
    var uf = buildUnitField();

    function projectPoly(poly) {
      return [
        [cx + poly[0][0] * r, cy + poly[0][1] * r],
        [cx + poly[1][0] * r, cy + poly[1][1] * r],
        [cx + poly[2][0] * r, cy + poly[2][1] * r],
        [cx + poly[3][0] * r, cy + poly[3][1] * r]
      ];
    }

    function inFrame(pts) {
      for (var i = 0; i < pts.length; i++) {
        if (pts[i][0] >= -1 && pts[i][0] <= W + 1 && pts[i][1] >= -1 && pts[i][1] <= H + 1) return true;
      }
      return false;
    }

    function polyD(pts) {
      return 'M' + n2(pts[0][0]) + ' ' + n2(pts[0][1]) +
        ' L' + n2(pts[1][0]) + ' ' + n2(pts[1][1]) +
        ' L' + n2(pts[2][0]) + ' ' + n2(pts[2][1]) +
        ' L' + n2(pts[3][0]) + ' ' + n2(pts[3][1]) + ' Z ';
    }

    var goldD = '';
    var orangeD = '';
    if (dose.rate > 0) {
      for (var i = 0; i < uf.thin.length; i++) {
        if (uf.thin[i].hash < dose.rate) {
          var tPts = projectPoly(uf.thin[i].poly);
          if (inFrame(tPts) && (!clearZone || !polyIntersectsRect(tPts, clearZone))) {
            goldD += polyD(tPts);
          }
        }
      }
      var orangeRate = dose.rate * SECOND_RATE;
      for (var j = 0; j < uf.fat.length; j++) {
        if (uf.fat[j].hash < orangeRate) {
          var fPts = projectPoly(uf.fat[j].poly);
          if (inFrame(fPts) && (!clearZone || !polyIntersectsRect(fPts, clearZone))) {
            orangeD += polyD(fPts);
          }
        }
      }
    }

    var quietEdge = clearZone && typeof clearZone.quietEdge === 'number' ? clearZone.quietEdge : null;
    var edgeD = '';
    var quietEdgeD = '';
    for (var e = 0; e < uf.edges.length; e++) {
      var p0 = uf.edges[e][0], p1 = uf.edges[e][1];
      var x0 = cx + p0[0] * r, y0 = cy + p0[1] * r;
      var x1 = cx + p1[0] * r, y1 = cy + p1[1] * r;
      if ((x0 >= -1 && x0 <= W + 1 && y0 >= -1 && y0 <= H + 1) ||
          (x1 >= -1 && x1 <= W + 1 && y1 >= -1 && y1 <= H + 1)) {
        var seg = 'M' + n2(x0) + ' ' + n2(y0) + 'L' + n2(x1) + ' ' + n2(y1);
        if (quietEdge !== null && segIntersectsRect(x0, y0, x1, y1, clearZone)) {
          quietEdgeD += seg;
        } else {
          edgeD += seg;
        }
      }
    }

    var inkRgb = onInk ? '252,243,228' : '26,26,26';
    return (goldD ? '<path fill="' + COLORS.gold + '" d="' + goldD + '"/>' : '') +
      (orangeD ? '<path fill="' + COLORS.orange + '" d="' + orangeD + '"/>' : '') +
      (quietEdgeD ? '<path d="' + quietEdgeD + '" fill="none" stroke="rgba(' + inkRgb + ',' + quietEdge + ')" stroke-width="' + n3(sw) + '"/>' : '') +
      (edgeD ? '<path d="' + edgeD + '" fill="none" stroke="rgba(' + inkRgb + ',' + dose.edge + ')" stroke-width="' + n3(sw) + '"/>' : '');
  }

  function renderFieldSVG(opts) {
    opts = opts || {};
    var W = opts.width || 600;
    var H = opts.height || 400;
    var outW = opts.outWidth || W;
    var outH = opts.outHeight || H;
    var doseKey = opts.dose || 'construction';
    var onInk = opts.ground === 'ink';
    var groundHex = onInk ? COLORS.ink : (STUDIO_GROUNDS[opts.ground] || COLORS.tile);
    var labelAttr = opts.label ? ' role="img" aria-label="' + escAttr(opts.label) + '"' : '';
    var clipId = 'sol-fld-clip';
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ' + W + ' ' + H + '" width="' + outW + '" height="' + outH + '"' + labelAttr + '>' +
      '<defs><clipPath id="' + clipId + '"><rect width="' + W + '" height="' + H + '"/></clipPath></defs>' +
      '<rect width="' + W + '" height="' + H + '" fill="' + groundHex + '"/>' +
      '<g clip-path="url(#' + clipId + ')">' + fieldInnerMarkup(W, H, doseKey, onInk) + '</g></svg>';
  }

  // ---- Dayground cropped-sun pure vector frame (36-degree tl-br arc) ----
  function daygroundArcPoint(W, H, t, R) {
    var bow = Math.tan(36 * RAD / 4) / 2;
    var diag = Math.SQRT1_2;
    var Pa = [-diag * R, -diag * R];
    var Pb = [W + diag * R, H + diag * R];
    var dx = Pb[0] - Pa[0];
    var dy = Pb[1] - Pa[1];
    var c = Math.hypot(dx, dy);
    var nx = -dy / c;
    var ny = dx / c;
    if (ny > 0) { nx = -nx; ny = -ny; }
    var s = bow * c;
    var mx = (Pa[0] + Pb[0]) / 2;
    var my = (Pa[1] + Pb[1]) / 2;
    var Rr = c * c / (8 * s) + s / 2;
    var ox = mx - nx * (Rr - s);
    var oy = my - ny * (Rr - s);
    var a0 = Math.atan2(Pa[1] - oy, Pa[0] - ox);
    var a1 = Math.atan2(Pb[1] - oy, Pb[0] - ox);
    var half = Math.asin(Math.min(1, c / (2 * Rr)));
    var d = a1 - a0;
    while (d > Math.PI) d -= 2 * Math.PI;
    while (d < -Math.PI) d += 2 * Math.PI;
    if (Math.abs(Math.abs(d) - 2 * half) > 1e-6) d = d > 0 ? 2 * half : -2 * half;
    var a = a0 + d * t;
    return [ox + Rr * Math.cos(a), oy + Rr * Math.sin(a)];
  }

  // ---- Backdrop Studio composer ----
  function renderBackdropSVG(opts) {
    opts = opts || {};
    var sz = STUDIO_SIZES[opts.size] || STUDIO_SIZES.social;
    var W = sz.w, H = sz.h;
    var motif = opts.motif || 'dayground-morning';
    var groundKey = opts.ground || 'tile';
    var groundHex = STUDIO_GROUNDS[groundKey] || COLORS.tile;
    var onInk = groundKey === 'ink';
    var lockupKind = opts.lockup || 'none';
    var minSide = Math.min(W, H);
    var pad = Math.round(0.065 * minSide);
    var clipId = 'sol-bd-clip';

    // Lockup dimensions
    var lw = 0, lh = 0;
    if (lockupKind === 'horizontal') {
      lh = Math.round((W === H ? 0.098 : 0.112) * minSide);
      lw = lh * (125.803 / 32.4);
    } else if (lockupKind === 'stacked') {
      lh = Math.round((W === H ? 0.195 : 0.245) * minSide);
      lw = lh * (27 / 32.766);
    }

    var body = '';
    var lx = 0, ly = 0;

    if (motif.indexOf('dayground-') === 0) {
      var tVal = motif === 'dayground-midday' ? 0.50 : (motif === 'dayground-evening' ? 0.78 : 0.22);
      var D = 1.05 * minSide;
      var pos = daygroundArcPoint(W, H, tVal, D / 2);
      body = placeMark(pos[0], pos[1], D, COLORS.gold, COLORS.orange);
      if (lockupKind !== 'none') {
        if (motif === 'dayground-morning') {
          lx = W - pad - lw;
          ly = H - pad - lh;
        } else {
          lx = pad;
          ly = H - pad - lh;
        }
      }
    } else if (motif === 'solar-instrument') {
      var b = buildSolarInstrument();
      var lineCol = onInk ? COLORS.tile : COLORS.ink;
      var instSide, ix, iy;
      if (lockupKind === 'none') {
        instSide = Math.round(0.86 * minSide);
        ix = (W - instSide) / 2;
        iy = (H - instSide) / 2;
      } else if (W > H) {
        instSide = Math.round(0.84 * H);
        var availW = W - pad - lw - pad;
        ix = Math.max(pad, (availW - instSide) / 2 + pad * 0.35);
        iy = (H - instSide) / 2;
        lx = W - pad - lw;
        ly = H - pad - lh;
      } else {
        instSide = Math.round((lockupKind === 'stacked' ? 0.63 : 0.67) * H);
        ix = (W - instSide) / 2;
        iy = Math.round(0.055 * H);
        lx = (W - lw) / 2;
        ly = H - pad - lh;
      }
      body = '<svg x="' + n2(ix) + '" y="' + n2(iy) + '" width="' + instSide + '" height="' + instSide + '" viewBox="' + b.viewBox.join(' ') + '">' +
        solarInnerMarkup(lineCol) + '</svg>';
    } else if (motif.indexOf('field-') === 0) {
      var doseKey = motif.slice(6);
      var fieldClear = null;
      if (lockupKind !== 'none') {
        lx = W - pad - lw;
        ly = H - pad - lh;
        var clearPad = Math.round((RING_R / 27) * Math.min(lw, lh));
        fieldClear = {
          x0: lx - clearPad,
          y0: ly - clearPad,
          x1: lx + lw + clearPad,
          y1: ly + lh + clearPad,
          quietEdge: doseKey === 'construction' ? 0.18 : null
        };
      }
      body = fieldInnerMarkup(W, H, doseKey, onInk, fieldClear);
    }

    var lockupLayer = '';
    if (lockupKind !== 'none') {
      lockupLayer += lockupSvg(lockupKind, lx, ly, lw, lh, onInk);
    }

    var labelAttr = opts.label ? ' role="img" aria-label="' + escAttr(opts.label) + '"' : '';
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ' + W + ' ' + H + '" width="' + W + '" height="' + H + '"' + labelAttr + '>' +
      '<defs><clipPath id="' + clipId + '"><rect width="' + W + '" height="' + H + '"/></clipPath></defs>' +
      '<rect width="' + W + '" height="' + H + '" fill="' + groundHex + '"/>' +
      '<g clip-path="url(#' + clipId + ')">' + body + lockupLayer + '</g></svg>';
  }

  // ---- Local zero-network download helpers ----
  function triggerBlobDownload(blob, filename) {
    var url = URL.createObjectURL(blob);
    var a = document.createElement('a');
    a.href = url;
    a.download = filename;
    document.body.appendChild(a);
    a.click();
    document.body.removeChild(a);
    setTimeout(function () { URL.revokeObjectURL(url); }, 1000);
  }

  function downloadSvg(svgStr, filename, onDone) {
    var blob = new Blob([svgStr], { type: 'image/svg+xml;charset=utf-8' });
    triggerBlobDownload(blob, filename);
    if (onDone) onDone();
  }

  function downloadPng(svgStr, width, height, filename, onDone) {
    var img = new Image();
    img.onload = function () {
      var canvas = document.createElement('canvas');
      canvas.width = width;
      canvas.height = height;
      var ctx = canvas.getContext('2d');
      ctx.drawImage(img, 0, 0, width, height);
      if (canvas.toBlob) {
        canvas.toBlob(function (blob) {
          if (blob) triggerBlobDownload(blob, filename);
          if (onDone) onDone();
        }, 'image/png');
      } else {
        var dataUrl = canvas.toDataURL('image/png');
        var a = document.createElement('a');
        a.href = dataUrl;
        a.download = filename;
        document.body.appendChild(a);
        a.click();
        document.body.removeChild(a);
        if (onDone) onDone();
      }
    };
    img.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(svgStr);
  }

  // ---- DOM mounting ----
  function mount(doc) {
    var live = doc.getElementById('copy-live');
    var studioApp = doc.getElementById('studio-app');
    var dlMsg = (studioApp && studioApp.getAttribute('data-downloaded')) || 'downloaded';

    function announce(msg) {
      if (live) { live.textContent = ''; live.textContent = msg; }
    }

    // 08 · quiet motion reduced-motion preview toggle
    var motionDemo = doc.getElementById('motion-demo');
    var motionBtn = doc.getElementById('motion-reduce-toggle');
    var motionLabel = doc.getElementById('motion-demo-label');
    if (motionDemo && motionBtn && motionLabel) {
      var osReduced = typeof window !== 'undefined' && window.matchMedia &&
        window.matchMedia('(prefers-reduced-motion: reduce)').matches;
      var isReduced = !!osReduced;

      function syncMotion() {
        motionDemo.classList.toggle('is-reduced', isReduced);
        motionDemo.classList.toggle('is-live-override', !isReduced && osReduced);
        motionBtn.setAttribute('aria-pressed', isReduced ? 'true' : 'false');
        var txt = isReduced ? motionLabel.getAttribute('data-static') : motionLabel.getAttribute('data-live');
        if (txt) motionLabel.textContent = txt;
      }
      syncMotion();
      motionBtn.addEventListener('click', function () {
        isReduced = !isReduced;
        syncMotion();
      });
    }

    // 09 · Solar Instrument interactive stage + exports
    var solarWrap = doc.getElementById('solar-interactive');
    var solarStage = doc.getElementById('solar-stage');
    if (solarWrap && solarStage) {
      var solarGround = 'cream';
      var solarBtns = solarWrap.querySelectorAll('button[data-solar-ground]');
      function renderSolarStage() {
        var alt = solarGround === 'ink'
          ? solarStage.getAttribute('data-alt-ink')
          : solarStage.getAttribute('data-alt-light');
        solarStage.innerHTML = renderSolarInstrumentSVG({ ground: solarGround, size: 640, label: alt });
      }
      renderSolarStage();
      solarBtns.forEach(function (btn) {
        btn.addEventListener('click', function () {
          solarGround = btn.getAttribute('data-solar-ground') === 'ink' ? 'ink' : 'cream';
          solarBtns.forEach(function (b) {
            b.setAttribute('aria-pressed', b === btn ? 'true' : 'false');
          });
          renderSolarStage();
        });
      });
      var solarSvgBtn = doc.getElementById('solar-dl-svg');
      if (solarSvgBtn) {
        solarSvgBtn.addEventListener('click', function () {
          var svg = renderSolarInstrumentSVG({ ground: solarGround, size: 2048 });
          downloadSvg(svg, 'solstone-solar-instrument-' + solarGround + '.svg', function () { announce(dlMsg); });
        });
      }
      var solarPngBtn = doc.getElementById('solar-dl-png');
      if (solarPngBtn) {
        solarPngBtn.addEventListener('click', function () {
          var svg = renderSolarInstrumentSVG({ ground: solarGround, size: 2048 });
          downloadPng(svg, 2048, 2048, 'solstone-solar-instrument-' + solarGround + '-2048.png', function () { announce(dlMsg); });
        });
      }
    }

    // 09 · The Field interactive stage + exports
    var fieldWrap = doc.getElementById('field-interactive');
    var fieldStage = doc.getElementById('field-stage');
    if (fieldWrap && fieldStage) {
      var fieldDose = 'construction';
      var fieldGround = 'cream';
      var doseBtns = fieldWrap.querySelectorAll('button[data-field-dose]');
      var groundBtns = fieldWrap.querySelectorAll('button[data-field-ground]');

      function renderFieldStage() {
        var alt = fieldDose === 'construction'
          ? fieldStage.getAttribute('data-alt-construction')
          : fieldStage.getAttribute('data-alt-filled');
        fieldStage.innerHTML = renderFieldSVG({ width: 600, height: 400, dose: fieldDose, ground: fieldGround, label: alt });
      }
      renderFieldStage();

      doseBtns.forEach(function (btn) {
        btn.addEventListener('click', function () {
          var d = btn.getAttribute('data-field-dose');
          if (DOSES[d]) {
            fieldDose = d;
            doseBtns.forEach(function (b) { b.setAttribute('aria-pressed', b === btn ? 'true' : 'false'); });
            renderFieldStage();
          }
        });
      });
      groundBtns.forEach(function (btn) {
        btn.addEventListener('click', function () {
          fieldGround = btn.getAttribute('data-field-ground') === 'ink' ? 'ink' : 'cream';
          groundBtns.forEach(function (b) { b.setAttribute('aria-pressed', b === btn ? 'true' : 'false'); });
          renderFieldStage();
        });
      });

      var fieldSvgBtn = doc.getElementById('field-dl-svg');
      if (fieldSvgBtn) {
        fieldSvgBtn.addEventListener('click', function () {
          var svg = renderFieldSVG({ width: 600, height: 400, dose: fieldDose, ground: fieldGround });
          downloadSvg(svg, 'solstone-field-' + fieldDose + '-' + fieldGround + '.svg', function () { announce(dlMsg); });
        });
      }
      var fieldPngBtn = doc.getElementById('field-dl-png');
      if (fieldPngBtn) {
        fieldPngBtn.addEventListener('click', function () {
          var svg = renderFieldSVG({ width: 600, height: 400, outWidth: 1800, outHeight: 1200, dose: fieldDose, ground: fieldGround });
          downloadPng(svg, 1800, 1200, 'solstone-field-' + fieldDose + '-' + fieldGround + '-1800x1200.png', function () { announce(dlMsg); });
        });
      }
    }

    // 09 · Backdrop Studio composer + exports
    var sizeSel = doc.getElementById('studio-size');
    var motifSel = doc.getElementById('studio-motif');
    var groundSel = doc.getElementById('studio-ground');
    var lockupSel = doc.getElementById('studio-lockup');
    var studioStage = doc.getElementById('studio-stage');
    if (studioApp && sizeSel && motifSel && groundSel && lockupSel && studioStage) {
      var previewAlt = studioApp.getAttribute('data-preview-alt') || 'solstone backdrop preview';

      function readState() {
        return {
          size: sizeSel.value,
          motif: motifSel.value,
          ground: groundSel.value,
          lockup: lockupSel.value
        };
      }

      function renderStudio() {
        var st = readState();
        studioStage.classList.toggle('is-square', st.size === 'square');
        studioStage.innerHTML = renderBackdropSVG({
          size: st.size,
          motif: st.motif,
          ground: st.ground,
          lockup: st.lockup,
          label: previewAlt
        });
      }
      renderStudio();

      [sizeSel, motifSel, groundSel, lockupSel].forEach(function (el) {
        el.addEventListener('change', renderStudio);
      });

      var stSvgBtn = doc.getElementById('studio-dl-svg');
      if (stSvgBtn) {
        stSvgBtn.addEventListener('click', function () {
          var st = readState();
          var sz = STUDIO_SIZES[st.size] || STUDIO_SIZES.social;
          var svg = renderBackdropSVG(st);
          var fname = 'solstone-backdrop-' + st.motif + '-' + st.ground + '-' + sz.w + 'x' + sz.h + '.svg';
          downloadSvg(svg, fname, function () { announce(dlMsg); });
        });
      }
      var stPngBtn = doc.getElementById('studio-dl-png');
      if (stPngBtn) {
        stPngBtn.addEventListener('click', function () {
          var st = readState();
          var sz = STUDIO_SIZES[st.size] || STUDIO_SIZES.social;
          var svg = renderBackdropSVG(st);
          var fname = 'solstone-backdrop-' + st.motif + '-' + st.ground + '-' + sz.w + 'x' + sz.h + '.png';
          downloadPng(svg, sz.w, sz.h, fname, function () { announce(dlMsg); });
        });
      }
    }
  }

  return {
    DOSES: DOSES,
    STUDIO_SIZES: STUDIO_SIZES,
    STUDIO_GROUNDS: STUDIO_GROUNDS,
    renderSolarInstrumentSVG: renderSolarInstrumentSVG,
    renderFieldSVG: renderFieldSVG,
    renderBackdropSVG: renderBackdropSVG,
    mount: mount
  };
});
