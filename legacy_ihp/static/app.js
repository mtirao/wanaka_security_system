(function () {
  function openModal(id) {
    var modal = document.getElementById(id);
    if (!modal) return;
    modal.classList.add('is-open');
    modal.setAttribute('aria-hidden', 'false');
    var firstInput = modal.querySelector('input:not([type="hidden"]):not([type="checkbox"]):not([type="radio"]), select');
    if (firstInput) {
      setTimeout(function () { firstInput.focus(); }, 30);
    }
    updateCustomArmSummary(modal);
  }

  function closeModal(modal) {
    if (!modal) return;
    modal.classList.remove('is-open');
    modal.setAttribute('aria-hidden', 'true');
  }

  function updateCustomArmSummary(root) {
    var modal = root || document.getElementById('custom-arm-modal');
    if (!modal) return;
    var summary = modal.querySelector('[data-custom-arm-summary]');
    var submitBtn = modal.querySelector('[data-custom-arm-submit]');
    if (!summary) return;
    var zones = modal.querySelectorAll('input[name="zoneIds"]:checked').length;
    var sensors = modal.querySelectorAll('input[name="sensorIds"]:checked').length;
    summary.textContent = zones + ' zone(s) · ' + sensors + ' sensor(s) selected';
    if (submitBtn) {
      submitBtn.disabled = (zones === 0 && sensors === 0);
    }
  }

  document.addEventListener('click', function (e) {
    var uuidGen = e.target.closest('[data-generate-uuid]');
    if (uuidGen) {
      e.preventDefault();
      var input = document.getElementById(uuidGen.getAttribute('data-generate-uuid'));
      if (input) {
        if (window.crypto && typeof window.crypto.randomUUID === 'function') {
          input.value = window.crypto.randomUUID();
        } else {
          input.value = 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, function (c) {
            var r = Math.random() * 16 | 0;
            var v = c === 'x' ? r : (r & 0x3 | 0x8);
            return v.toString(16);
          });
        }
        input.focus();
      }
      return;
    }

    var pageLink = e.target.closest('a[data-events-page-link="true"]');
    if (pageLink) {
      e.preventDefault();
      var href = pageLink.getAttribute('href');
      var card = document.getElementById('recent-events-card');
      if (!href || !card) return;
      card.style.opacity = '0.65';
      fetch(href, { credentials: 'same-origin' })
        .then(function (resp) {
          if (!resp.ok || resp.redirected) {
            window.location.href = href;
            return null;
          }
          return resp.text();
        })
        .then(function (html) {
          if (!html) return;
          var doc = new DOMParser().parseFromString(html, 'text/html');
          var freshCard = doc.getElementById('recent-events-card');
          if (!freshCard) {
            window.location.href = href;
            return;
          }
          card.innerHTML = freshCard.innerHTML;
          card.style.opacity = '';
          if (window.history && window.history.replaceState) {
            window.history.replaceState(null, '', href);
          }
        })
        .catch(function () {
          card.style.opacity = '';
          window.location.href = href;
        });
      return;
    }

    var opener = e.target.closest('[data-modal-open]');
    if (opener) {
      e.preventDefault();
      openModal(opener.getAttribute('data-modal-open'));
      return;
    }

    var closer = e.target.closest('[data-modal-close]');
    if (closer) {
      e.preventDefault();
      closeModal(closer.closest('.wanaka-modal-backdrop'));
      return;
    }

    if (e.target.classList && e.target.classList.contains('wanaka-modal-backdrop')) {
      closeModal(e.target);
    }
  });

  document.addEventListener('keydown', function (e) {
    if (e.key === 'Escape') {
      document.querySelectorAll('.wanaka-modal-backdrop.is-open').forEach(closeModal);
    }
  });

  // Sync zone checkbox -> child sensors in Custom Arm modal, and update summary counter
  document.addEventListener('change', function (e) {
    var target = e.target;
    if (!target) return;

    if (target.matches('#custom-arm-modal input[name="zoneIds"]')) {
      var sensorIdsAttr = target.getAttribute('data-zone-sensors') || '';
      var ids = sensorIdsAttr ? sensorIdsAttr.split(',').filter(Boolean) : [];
      var modal = document.getElementById('custom-arm-modal');
      ids.forEach(function (sid) {
        var cb = modal.querySelector('input[name="sensorIds"][value="' + sid + '"]');
        if (cb) cb.checked = target.checked;
      });
      updateCustomArmSummary(modal);
    } else if (target.matches('#custom-arm-modal input[name="sensorIds"]')) {
      updateCustomArmSummary(document.getElementById('custom-arm-modal'));
    }

    // Smart STAY preset default when switching Sensor Type tile in Register Sensor modal
    if (target.matches('#register-sensor-modal input[name="sensorType"]')) {
      var stayCheckbox = document.querySelector('#register-sensor-modal input[name="armStay"]');
      if (stayCheckbox) {
        stayCheckbox.checked = (target.value !== 'MOTION');
      }
    }
  });

  // Top progress shimmer bar on form submit
  document.addEventListener('submit', function () {
    var bar = document.getElementById('wanaka-progress-bar');
    if (bar) bar.classList.add('is-loading');
  });

  // Live polling while an arm/disarm MQTT confirmation session is pending
  function initArmStatusPolling() {
    var banner = document.querySelector('[data-arm-pending="true"]');
    if (!banner) return;

    function formatRemaining(secs) {
      var m = Math.floor(secs / 60);
      var s = secs % 60;
      return m + 'm ' + (s < 10 ? '0' : '') + s + 's remaining';
    }

    var timer = setInterval(function () {
      fetch('/arm/status', { headers: { 'Accept': 'application/json' }, credentials: 'same-origin' })
        .then(function (resp) { return resp.ok ? resp.json() : null; })
        .then(function (data) {
          if (!data) return;
          if (data.state !== 'PENDING') {
            clearInterval(timer);
            window.location.reload();
            return;
          }

          var countEl = banner.querySelector('[data-arm-progress-count]');
          if (countEl) {
            countEl.textContent = data.confirmedCount + ' / ' + data.totalCount + ' sensor(s) confirmed';
          }

          var barEl = banner.querySelector('[data-arm-progress-bar]');
          if (barEl && data.totalCount > 0) {
            var pct = Math.round(((data.confirmedCount + data.failedCount) / data.totalCount) * 100);
            barEl.style.width = Math.max(8, pct) + '%';
          }

          var remEl = banner.querySelector('[data-arm-remaining]');
          if (remEl && typeof data.remainingSeconds === 'number') {
            remEl.textContent = formatRemaining(data.remainingSeconds);
          }

          (data.confirmedUuids || []).forEach(function (u) {
            var pill = banner.querySelector('[data-arm-sensor-pill="' + u + '"]');
            if (pill) {
              pill.className = 'wanaka-badge wanaka-badge-emerald';
              pill.textContent = 'Confirmed';
            }
          });

          (data.failedUuids || []).forEach(function (u) {
            var pill = banner.querySelector('[data-arm-sensor-pill="' + u + '"]');
            if (pill) {
              pill.className = 'wanaka-badge wanaka-badge-rose';
              pill.textContent = 'Error';
            }
          });
        })
        .catch(function () {
          // Ignore transient network errors and retry on next interval
        });
    }, 2000);
  }

  // Live polling for incoming MQTT alert/warn/fail sensor events on the Dashboard
  function initDashboardLivePolling() {
    var root = document.querySelector('[data-dashboard-live-sig]');
    if (!root) return;
    var currentSig = root.getAttribute('data-dashboard-live-sig') || '';

    setInterval(function () {
      // Do not interrupt the user while a modal is open or while arming spinner is actively polling
      if (document.querySelector('.wanaka-modal-backdrop.is-open')) return;
      if (document.querySelector('[data-arm-pending="true"]')) return;

      fetch('/dashboard/live', { headers: { 'Accept': 'application/json' }, credentials: 'same-origin' })
        .then(function (resp) { return resp.ok ? resp.json() : null; })
        .then(function (data) {
          if (!data || typeof data.signature !== 'string') return;
          if (data.signature !== currentSig) {
            window.location.reload();
          }
        })
        .catch(function () {
          // Ignore transient network errors and retry on next interval
        });
    }, 3000);
  }

  function initAllPolling() {
    initArmStatusPolling();
    initDashboardLivePolling();
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', initAllPolling);
  } else {
    initAllPolling();
  }
})();
