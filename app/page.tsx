import type { Metadata } from "next";
import Link from "next/link";
import { ebGaramond } from "@/app/fonts";
import { RegistryHeader } from "@/components/registry-header";
import { RegistryFooter } from "@/components/registry-footer";
import { PublicMaintenanceGate } from "@/components/public-maintenance-gate";
import { CommissionVideo } from "@/components/commission-video";
import "./commission-home.css";

export const metadata: Metadata = {
  title: { absolute: "Commission on Worship and Liturgy | Diocese of Kalookan" },
  description: "The Diocesan Commission on Worship and Liturgy accompanies ministers across the Diocese of Kalookan.",
};

export default function Home() {
  return <PublicMaintenanceGate>
    <div className="cowl-home">
      <RegistryHeader current="home" />
      <main id="main" tabIndex={-1}>
        <section className="commission-home-hero" aria-labelledby="home-title">
          <CommissionVideo />
          <div className="commission-wrap">
            <div className="commission-intro">
              <p className="commission-tag">Roman Catholic Diocese of Kalookan</p>
              <h1 id="home-title" className={ebGaramond.className}>Diocesan Commission<br />on <i>Worship and Liturgy</i></h1>
              <p className="commission-lead">We walk with the ministers who lead our parishes and mission stations in worship, so that wherever Kalookan gathers, from the cathedral to a room in a coastal settlement, we pray as one Church.</p>
              <div className="commission-actions">
                <Link className="commission-cta primary" href="#commission">The Commission <span aria-hidden="true">→</span></Link>
                <Link className="commission-cta secondary" href="/verify">Verify a Minister <span aria-hidden="true">→</span></Link>
              </div>
            </div>
          </div>
        </section>
        <section className="commission-summary" id="commission" tabIndex={-1}>
          <div className="commission-wrap">
            <div>
              <p className="commission-label">WHAT WE DO</p>
              <h2 className={ebGaramond.className}>Beside the ministers, not above them.</h2>
              <p>Our liturgy is led by lectors, servers, commentators, choirs, Eucharistic ministers and the priests they serve with. We assist them in leading their communities in worship, listen to what each parish and mission station needs, relay the Church&apos;s liturgical norms, and answer questions about practice, so that the Diocese celebrates as one.</p>
            </div>
            <div className="commission-service">
              <p className="commission-label">MINISTRY REGISTRY</p>
              <h2 className={ebGaramond.className}>Know who is serving.</h2>
              <p>A shared record of the ministers serving across our Diocese, by parish and ministry. It lets parishes see who serves beside them, and lets us stay in touch with every minister.</p>
              <Link className="commission-textlink" href="/verify">Verify a liturgical minister →</Link>
            </div>
          </div>
        </section>
      </main>
      <RegistryFooter />
    </div>
  </PublicMaintenanceGate>;
}
