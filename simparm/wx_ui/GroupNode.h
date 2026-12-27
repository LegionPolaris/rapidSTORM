#ifndef SIMPARM_WX_UI_GROUPNODE_H
#define SIMPARM_WX_UI_GROUPNODE_H

#include "simparm/wx_ui/Node.h"
#include "simparm/wx_ui/GUIHandle.h"
#include "simparm/wx_ui/Sizer.h"

namespace simparm {
namespace wx_ui {

/* A group of options, shown as a titled card: a rounded panel with a
 * small-caps header and the option grid inside it. The card is the
 * parent window of every widget in the group, so it is created before
 * the children are, in the constructor. */
class GroupNode : public InnerNode {
    Sizer sizer;
    boost::shared_ptr<Window> card;
    WindowSpecification window;
    std::string description;

public:
    GroupNode( boost::shared_ptr<Node> n, std::string name );
    virtual void set_description( std::string d ) { description = d; window.name = d; }
    boost::shared_ptr< Window > get_parent_window() { return card; }
    void add_entry_line( LineSpecification& l );
    void add_full_width_line( WindowSpecification& w );
    void add_full_width_sizer( SizerSpecification& w ) { sizer.add_full_width_sizer(w); }
    boost::function0<void> get_relayout_function();
    void initialization_finished();
};

}
}

#endif
